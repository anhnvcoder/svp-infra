# 16. Buổi stg

← [15. Chi phí](15-cost.md) · [Mục lục](README.md)

## Tổng quan

Chương này giải thích một buổi stg từ đầu tới cuối: mỗi pha làm gì, vì sao nó tồn tại, AWS đổi gì, output đúng trông thế nào và xem ở
đâu. Đọc nó thay cho chạy lại: buổi tốn tiền, và nhiều lỗi chỉ lộ khi gọi API thật. Lệnh không nằm ở đây; mỗi pha trỏ tới mục của
[runbook buổi](../runbooks/session-stg.md), nơi giữ lệnh, kết quả mong đợi và bẫy.

Một buổi là một lượt dựng, kiểm, gỡ trong cùng một ngày, tối đa 4 giờ: dựng env stg trong account `svp-stg` (root `aws/envs/stg`), cài
Argo CD (root `aws/gitops/stg`) để nó kéo phần còn lại từ `svp-gitops`, chạy phép kiểm `lõi` (smoke qua CloudFront, phát video, cảnh
báo, mesh, bảo vệ account), rồi gỡ sạch và quét đồ sót ở account stg lẫn management. svp chạy theo buổi vì env stg chạy liên tục tốn
khoảng 1 440 USD mỗi tháng, còn một buổi đo được 5,46 USD (chương [15. Chi phí](15-cost.md#chi-phí)). Cái giá: mỗi buổi chờ MSK, EKS,
CloudFront dựng và gỡ, và một lỗi của code chỉ lộ khi tiền đã chạy.

Số đo của một buổi stg đường lõi (bảng "Số đo buổi" ở [phụ lục
ADR-0084](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/appendix/0084-stg-msk-media-sizing.md#số-đo-buổi)): cả buổi 4h29m từ
mốc `session-start` tới hai lượt quét sạch, gồm khoảng 1 giờ sửa apply đỏ và gỡ deadlock wave (mục [Kiểm tra và vận
hành](#kiểm-tra-và-vận-hành)). Phí của buổi đó: 5,46 USD theo Cost Explorer, không gồm KMS (tính ở phí giữ) và thuế.

Người học chạy mọi lệnh và dán output lại; AI không chạy lệnh nào chạm account hay cluster. Đường chính là ba lệnh
`session.sh up|check|down stg` ([`scripts.md`](../reference/scripts.md#sessionsh)), gói đúng chuỗi bước của bảng
[Thứ tự](../runbooks/session-stg.md#thứ-tự); chương này đi theo chuỗi đó.

| Câu hỏi | Pha, chỗ xem |
| --- | --- |
| Account, DNS, quota có sẵn sàng trước khi tiêu tiền không? | Pha 1–2, terminal (script chỉ đọc) |
| Từ lúc nào buổi tính tiền theo giờ? | Pha 4, bước 9 (apply root env) tới khi gỡ xong pha 10 |
| Máy người học tới API EKS private bằng đường nào? | Pha 5, tunnel Session Manager tới bastion |
| Ứng dụng lên cluster bằng đường nào, theo thứ tự nào? | Pha 6–7, Argo CD UI, `kubectl --context svp-stg` |
| Hệ thống chạy đúng chưa? | Pha 8, output của phép kiểm, console, CloudWatch |
| Gỡ có sạch không, còn gì tính tiền? | Pha 9–11, hai lượt `sweep.sh` |

| Account | Region | Vòng đời | Root Terraform |
| --- | --- | --- | --- |
| `svp-stg` | `ap-southeast-1` (`us-east-1` cho WAF, cert ACM và log chuẩn của CloudFront) | theo buổi | `aws/envs/stg`, `aws/gitops/stg`; `aws/accounts/stg` chỉ phần cờ `session` |
| management | toàn cục | sống lâu | không root nào; `sweep.sh mgmt` chỉ đọc |

**Pha của buổi.** Mười một pha, theo bảng [Thứ tự](../runbooks/session-stg.md#thứ-tự). Cột thời gian ghi số đo khi có (phụ lục ADR-0084);
pha không có số đo ghi hạn của bảng Thứ tự, là trần chứ không phải số đo.

| Pha | Bước runbook | Dựng hay gỡ | Thời gian |
| --- | --- | --- | --- |
| 1. `Chuẩn bị` | trước bước 1: điều kiện, mở terminal, kiểm trước buổi | không tạo gì, chỉ đọc | không có trong bảng Thứ tự |
| 2. `Kiểm account và DNS` | 1–2 | chỉ đọc | hạn 4 phút |
| 3. `Mở tính năng của buổi` | 3–5, root `aws/accounts/stg` | dựng workspace AMG khi cờ `session`; cờ `off`: không gì | hạn 17 phút |
| 4. `Dựng env` | 6–10, root `aws/envs/stg`, khoá ký media | dựng mạng, EKS, RDS, MSK, ElastiCache, edge, media | đo: MSK dựng 24m54s, phần dài nhất của apply; hạn 78 phút |
| 5. `Tunnel, secret, cache image` | tunnel tới API, 11, làm nóng cache ECR | ghi entry `svp/stg/*`, kéo image vào cache | hạn 5 phút (bước 11) |
| 6. `Cài Argo CD` | 12–14, root `aws/gitops/stg` | dựng Argo CD và Application gốc (đối tượng Kubernetes) | hạn 22 phút |
| 7. `Chờ Argo CD` | 15 | Argo CD dựng mọi Application, Karpenter dựng node | hạn 45 phút |
| 8. `Phép kiểm lõi` | 16 và finding bảo mật | chỉ đọc, trừ upload của smoke và alarm thử | đo: smoke 52 s; hạn tới mốc 3 giờ |
| 9. `Gỡ trong cluster và root gitops` | 20–22 | gỡ thứ Kubernetes tạo trong account, rồi root gitops | đo: ~15 phút, rồi 5 tài nguyên trong 47 s |
| 10. `Gỡ env` | 23–27 | xoá backup của buổi, gỡ root env | đo: 394 tài nguyên trong ~17 phút |
| 11. `Đóng tính năng và quét sót` | 28–31 | gỡ workspace AMG khi cờ `session`, quét hai account | hạn 25 phút |

## Kiến trúc

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../diagrams/16-stg-session-dark.svg">
  <img src="../diagrams/16-stg-session.svg" alt="Một buổi stg đi một chiều, dựng → kiểm → gỡ: mỗi pha làm gì, mất bao lâu?">
</picture>

Buổi đi một chiều, không quay lại pha trước: bước đỏ thì sửa và chạy lại đúng bước đó, muốn bỏ buổi thì sang đường gỡ (pha 9). Màu theo
việc của pha: xanh lam là kiểm trước khi tiêu tiền, xám là dựng, xanh lục là kiểm hệ thống, cam là gỡ, đỏ cam là khối tổng của
cả buổi. "đo" là số của một buổi đường lõi, "hạn" là trần của bảng Thứ tự.

| Thành phần | Ở đâu | Vai trong buổi |
| --- | --- | --- |
| `session.sh` (`up`, `check`, `down`) | máy người học | Chạy chuỗi bước theo bảng Thứ tự, dừng ở bước đỏ, chạy tiếp từ mốc cuối |
| Thư mục buổi (`SVP_SESSION_DIR`) | máy người học, `.session/<giờ UTC>/`, git bỏ qua | `timeline.tsv` (mốc), file text của mỗi plan, `cluster-values.json`, log |
| Root `aws/envs/stg` | account `svp-stg`, state ở bucket của account đó | Mọi tài nguyên AWS tính tiền theo giờ của buổi |
| Root `aws/gitops/stg` | cluster EKS `svp-stg`, qua tunnel | Argo CD, cluster Secret, ApplicationSet |
| Tunnel SSM | terminal thứ hai, cổng `127.0.0.1:6444` | Đường duy nhất tới API của cluster |
| `sweep.sh stg`, `sweep.sh mgmt` | máy người học, chỉ đọc | Chứng minh gỡ sạch: buổi chỉ xong khi cả hai exit 0 |

## Kịch bản thực tế

**Câu hỏi của chương:** một buổi stg đi từ account `svp-stg` chỉ có baseline tới env chạy smoke qua CloudFront, rồi về lại account chỉ có
baseline, qua những pha nào, và ở mỗi pha nhìn đâu để biết nó đúng?

Điều kiện: nền của tổ chức và account stg đã áp (chương 01–08), cờ của `aws/paid-features.json` ở giá trị của file (`managed_grafana`
`off`), đường mặc định: chỉ phép kiểm `lõi`. Mỗi mục dưới là một pha; "output đúng" rút gọn, không phải lệnh.

### 1. Chuẩn bị

- **Làm gì:** kiểm mười hai [điều kiện trước](../runbooks/session-stg.md#điều-kiện-trước) (baseline stg, DNS uỷ quyền, code đã merge,
  công cụ trên máy, file backend và `stg.auto.tfvars`, nền bảo mật, edge, nền tảng managed, backup, gộp key KMS); [mở
  terminal](../runbooks/session-stg.md#mở-terminal): một lần `aws sso login` cho cả tám profile, biến account từ `accounts.sh`, thư mục
  buổi mới; đọc trước buổi: gói CloudFront, loại account, quota vCPU và chu kỳ luật AMP, cờ chi phí, bản Session Manager plugin.
- **Vì sao:** mọi thứ hỏng ở pha này hỏng trước khi tốn tiền. Thư mục buổi giữ `timeline.tsv`, mốc UTC mà script đọc để chạy tiếp từ bước
  đỏ và để từ chối gỡ sai thứ tự; terminal đóng giữa buổi thì mở lại với **đúng thư mục đó**, không thư mục mới.
- **AWS:** không tạo gì; chỉ đọc Organizations, STS, API Free Tier, Service Quotas, Pricing Plan Manager.
- **Output đúng:** năm dòng `ok SVP_AWS_<…>_ACCOUNT_ID: account svp-<tên>, ACTIVE`, tám dòng `ok account … of <tên>`, `ok no CloudFront
  flat-rate plan in stg`, `ok account plan of stg is PAID`, mỗi quota một `ok`, `ok session-manager-plugin <bản> (at least 1.2.896)`.
- **Xem ở đâu:** terminal; quota đỏ thì Service Quotas (account `svp-stg`, `ap-southeast-1`).

### 2. Kiểm account và DNS

- **Làm gì:** [bước 1](../runbooks/session-stg-deploy.md#1-kiểm-account) so account của profile `anhnv-stg` với biến account; [bước
  2](../runbooks/session-stg-deploy.md#2-kiểm-dns) hỏi bản ghi `NS` của zone `stg.aws.<domain>` ở `1.1.1.1` và `8.8.8.8`.
- **Vì sao:** mọi script chạm account tự kiểm lại account trước lệnh đầu, nên `tf.sh` không bao giờ apply nhầm account. Zone stg là zone
  con hai nấc (`aws.<domain>` ở account prd, rồi DNS cha): uỷ quyền sai thì validation cert ACM của ba tên hỏng giữa apply, khi EKS, RDS đã
  tính tiền.
- **AWS:** chỉ đọc STS và output `name_servers` của `aws/accounts/stg`.
- **Output đúng:** `ok account <12 số> of stg, …AWSReservedSSO_SvpAdmin_…`; `ok hosted zone …`, `ok resolver 1.1.1.1 …`,
  `ok resolver 8.8.8.8 …`.
- **Xem ở đâu:** Route 53 → Hosted zones → `stg.aws.<domain>` (account `svp-stg`): bản ghi `NS` khớp tên mà resolver trả.

### 3. Mở tính năng của buổi

- **Làm gì:** [bước 3–5](../runbooks/session-stg-deploy.md#35-root-account-mở-tính-năng-của-buổi) plan và apply root `aws/accounts/stg`
  với `session_open=true`. Với cờ của file, ba lệnh in `ok no session feature of stg …` và không chạy gì.
- **Vì sao:** chỉ Amazon Managed Grafana có giá trị `session`: workspace mới mỗi buổi, không dữ liệu cần giữ (chương 15, [Chỉ AMG đi theo
  buổi](15-cost.md#chỉ-amg-đi-theo-buổi)). Bước có mặt cả khi cờ `off` để stg và prd chạy cùng một chuỗi bước; `tf.sh stg env plan` từ chối
  khi cờ là `session` mà bước này chưa áp.
- **AWS:** cờ `session`: bảy tài nguyên dưới `module.observability` (workspace AMG `svp-stg`, role và policy, hai role association,
  service account `svp-grafana-operator`, tham số SSM `/svp/stg/grafana-workspace-id`). Cờ `off`: không gì.
- **Output đúng:** `ok no session feature of stg in aws/paid-features.json: …` ba lần.

### 4. Dựng env

- **Làm gì:** [bước 6–10](../runbooks/session-stg-deploy.md#610-root-env-init-khoá-ký-plan-lưu-file-đọc-apply-file-đó-kích-hoạt-khoá-ký):
  init root env vào bucket state của account stg (`-reconfigure`, không migrate state); sinh khoá ký URL premium ô `a` (khoá riêng ngoài
  repo, khoá công khai vào file mà plan đọc); plan lưu file và bản text ở thư mục buổi; đọc bản text; apply đúng file đó; kích hoạt khoá
  ký (ID và khoá riêng vào entry `svp/stg/media-signing`); bấm link xác nhận email của topic `svp-stg-alarms`.
- **Vì sao:** apply chỉ nhận plan đã đọc, không plan lại tại chỗ. Lần đầu mỗi buổi plan chỉ có `to add`: có `change` hay `destroy` là state
  còn tài nguyên của buổi trước. Sau bước 8 là điểm dừng cuối không tốn tiền; **từ bước 9 buổi tính tiền theo giờ**, muốn dừng thì đi đường
  gỡ, không để env đứng đó.
- **AWS:** root `aws/envs/stg`, 394 tài nguyên theo lần gỡ của buổi đo: VPC bốn tầng subnet, một NAT, endpoint interface một AZ; EKS
  `svp-stg` với node group `system` (on-demand), Karpenter (hàng đợi SQS, rule EventBridge, role), bastion `t4g.nano` của Session Manager;
  RDS PostgreSQL `db.t4g.small` một AZ; MSK 2 × `kafka.m7g.large` (KRaft); ElastiCache for Valkey một node `cache.t4g.micro`; edge (ALB
  internal `svp-stg-edge`, VPC origin, distribution `svp-stg-web`, `svp-stg-api`, `svp-stg-media`, ba web ACL ở `us-east-1`, cert ACM);
  KMS key theo buổi (RDS, MSK, alarm, `uploads`, Secret của EKS); topic SNS và alarm của dịch vụ managed. Entry `kafka-admin`,
  `kafka-users`, `valkey-users` có giá trị ngay trong apply: Terraform sinh mật khẩu write-only, ghi cùng một giá trị vào secret SCRAM,
  user ElastiCache và entry, không vào plan hay state. Vì sao từng phần: chương [09](09-envs-network.md), [10](10-eks.md),
  [11](11-data.md), [12](12-media-edge.md).
- **Thời gian:** các phần dựng song song; MSK là phần dài nhất, 24m54s ở buổi đo. EKS ~10–15 phút, RDS ~10 phút, CloudFront và cert ACM
  ~5–15 phút là ước của runbook.
- **Output đúng:** `Plan: N to add, 0 to change, 0 to destroy` cùng đường dẫn file text; `Apply complete! …`; hai dòng `Creation complete
  after …` của `module.msk.aws_msk_cluster.this` và `module.elasticache.aws_elasticache_replication_group.this`; `ok entry
  svp/stg/media-signing: key <ID> of slot a (not shown), …`; chữ `confirmed` cho subscription email.
- **Xem ở đâu:** account `svp-stg`, `ap-southeast-1`: EKS → Clusters → `svp-stg` (Active; tab Compute có node group `system`), Amazon MSK →
  Clusters (`Creating` rồi `Active`), ElastiCache → Valkey caches, RDS → Databases. CloudFront (toàn cục): ba distribution `Deploying`
  rồi `Enabled`. WAF & Shield → Web ACLs, chọn Global (CloudFront): ba web ACL. Hộp thư `alarm_email`: thư "AWS Notification -
  Subscription Confirmation", có khi ở mục spam.

### 5. Tunnel, secret, cache image

- **Làm gì:** mở [tunnel tới API](../runbooks/session-stg-deploy.md#tunnel-tới-api-sau-bước-9-trước-bước-11) ở terminal thứ hai: phiên port
  forwarding của Session Manager tới bastion, cổng local `127.0.0.1:6444`. [Bước 11](../runbooks/session-stg-deploy.md#11-giá-trị-secret)
  ghi context `svp-stg`, `cluster-values.json`, rồi `make eks-secrets` của svp-backend ghi các entry `svp/stg/*` từ `.env` (mật khẩu master
  RDS đọc vào môi trường của đúng lệnh đó, không ra file). [Làm nóng
  cache](../runbooks/session-stg-deploy.md#làm-nóng-cache-sau-bước-11-trước-bước-12): `image-list.sh` của svp-backend liệt kê mọi image
  bên thứ ba của bản render eks (ref, tag và digest ghim), `ecr-warm.sh` kéo từng image theo tag qua pull-through cache rồi so digest.
- **Vì sao:** endpoint công khai của API tắt, nên mọi lệnh tới cluster (`kubectl`, script, root gitops, port-forward của Argo CD UI) đi qua
  một phiên SSM. Entry phải có trước Argo CD: External Secrets dựng Secret của cluster từ chúng. Cache phải ấm trước Argo CD: mọi image ghim
  digest, mà ECR không kéo theo digest một image pull-through chưa từng thấy
  ([ADR-0062](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0062-ecr-registry-ci-oidc.md) §7).
- **AWS:** Secrets Manager có giá trị cho mọi entry `svp/stg/*`; ECR tạo repo cache theo tiền tố và lưu image.
- **Output đúng:** tunnel chạy, không lỗi; `skip managed_grafana of stg is off …`, `ok entries svp/stg/* written (…)`, mốc
  `secrets-written`; mỗi image một `ok`, cuối `ok every image of … in the cache of stg at its pinned digest; …`.
- **Xem ở đâu:** Secrets Manager → Secrets, lọc `svp/stg/`; ECR → Private registry → Repositories (repo cache mang tên tiền tố upstream).

### 6. Cài Argo CD

- **Làm gì:** [bước 12–14](../runbooks/session-stg-deploy.md#1214-root-gitops-argo-cd-và-root-gitops) init, plan, apply root
  `aws/gitops/stg`: namespace có nhãn Pod Security → release Argo CD → AppProject → cluster Secret `in-cluster` (nhãn env, kiến trúc node,
  annotation `svp.io/cluster-values`) → ApplicationSet `svp-bootstrap`, nó tạo Application `svp-root`. Plan fetch `svp-gitops`, giải nén
  chart `svp-cluster` ở `revision` của `envs/stg/charts.yaml` vào thư mục buổi; provider Helm đọc cấu hình repo Helm trong thư mục buổi,
  không của máy.
- **Vì sao:** Terraform chỉ làm phần cluster mới chưa tự làm được; từ `svp-root` trở đi Argo CD tự kéo mọi thứ. Root riêng khỏi root env vì
  provider Kubernetes cần API lúc plan, mà API chỉ tới được qua tunnel (chương 13, [Ranh giới Terraform và Argo
  CD](13-gitops.md#ranh-giới-terraform-và-argo-cd)).
- **AWS:** không tài nguyên AWS tính tiền; chỉ đối tượng Kubernetes trong cluster (15 tài nguyên ở buổi đo: namespace dự án, ba
  `helm_release`, Secret).
- **Output đúng:** `ok chart svp-cluster at <sha>`; file text chỉ thêm namespace, ba `helm_release`, Secret `in-cluster`; `Apply complete!
  …` và output `bootstrap_revision`.

### 7. Chờ Argo CD

- **Làm gì:** [bước 15](../runbooks/session-stg-deploy.md#15-chờ-argo-cd) chờ Application `svp-observability` Healthy, chạy `make
  eks-glitchtip-init` (DSN của GlitchTip vào entry), chờ `svp-root` Synced và Healthy, rồi chờ target group `svp-stg-envoy` của ALB edge có
  target `healthy`. Mỗi lần chờ tối đa 30 phút.
- **Vì sao:** `svp-apps` chỉ sang wave kế khi mọi Application của wave trước Healthy, nên thứ tự là dữ liệu: wave thấp là controller nền
  tảng (Karpenter trước hết), wave 1 là `svp-cluster` cùng bốn release Istio, giữa là dữ liệu, observability, rồi các service, cuối là
  OpenCost; danh sách ở `argocd/apps/components.json` của `svp-gitops`. Smoke đi qua CloudFront, ALB rồi Envoy, nên cần target healthy.
- **AWS:** Karpenter dựng node Spot cho workload cạnh node group `system`; Load Balancer Controller đăng ký pod Envoy vào target group của
  Terraform (TargetGroupBinding `svp-envoy`); External Secrets đọc Secrets Manager; ACK tạo luật và Alertmanager ở workspace AMP.
- **Output đúng:** `ok every Application Synced and Healthy on svp-stg`, mốc `svp-root-healthy`, rồi `ok the edge's target group has a
  healthy target; …`, mốc `edge-healthy`. Email `PublicUptimeBudgetBurn` lúc dựng là probe chạy trước service: chờ, không điều tra.
- **Xem ở đâu:** Argo CD UI và `kubectl` (mục [Các dịch vụ và cách svp dùng](#các-dịch-vụ-và-cách-svp-dùng)); EC2 → Target groups →
  `svp-stg-envoy` → Targets; EKS → `svp-stg` → Compute: node mang nhãn `karpenter.sh/nodepool`.

### 8. Phép kiểm lõi

Bước 16 của đường mặc định chạy `measure.sh stg --smoke` rồi các mục `lõi` của năm trang phép kiểm; phép `chuẩn ngành` (thang k6, diễn tập
khôi phục, dashboard) chọn bật trước buổi ([Phép kiểm lõi và chuẩn
ngành](../runbooks/session-stg.md#phép-kiểm-lõi-và-chuẩn-ngành)). Không phép nào ở đây dựng thêm tài nguyên.

| Phép kiểm | Chứng minh gì | Output đúng (rút gọn) | Xem ở đâu |
| --- | --- | --- | --- |
| [Smoke](../runbooks/session-stg-check-release.md#smoke) | Đăng ký, đăng nhập, upload tới `READY`, phát qua CDN, feed, like, view, luồng premium qua `https://api.<domain>` | `smoke: all steps passed`, mốc `smoke-ok`; 52 s ở buổi đo | terminal |
| [Commit status](../runbooks/session-stg-check-release.md#commit-status-argocdstg) | Commit đang chạy ở stg có status `argocd/stg`, điều kiện của promote prd | 40 hex, `success …`, `on-main`; một `failure` trước đó lúc `svp-root` Degraded không chặn | GitHub, commit của `svp-gitops` |
| [Phát video, CORS](../runbooks/session-stg-check-edge-media.md#phát-video-và-cors-của-media) | CDN media trả playlist cho web | `HTTP/2 200`, `access-control-allow-origin` bằng origin của web (response headers policy `svp-stg-media`) | trình duyệt, terminal |
| [Alarm tới email](../runbooks/session-stg-check-security.md#alarm-tới-email) | Đường CloudWatch alarm → SNS → email | thư `ALARM` có URL runbook, rồi `OK` | CloudWatch → Alarms; hộp thư |
| [Luật trên AMP](../runbooks/session-stg-check-managed.md#nền-tảng-managed-d-luật-cảnh-báo-trên-amp) | Luật và Alertmanager của chart ở AMP | `svp-alerts`, `slo-generated` `ACTIVE`; Alertmanager `ACTIVE`; mỗi nhóm luật chu kỳ `30` | Amazon Managed Service for Prometheus → workspace → Rules management |
| [Transcode](../runbooks/session-stg-check-edge-media.md#phép-kiểm-transcode) (a), [(f)](../runbooks/session-stg-check-edge-media.md#transcode-f-hàng-đợi-rỗng) | Upload đi qua MediaConvert, hàng đợi rỗng sau đó | `record-job COMPLETE` bằng số video `READY`; hàng đợi `0 0` | MediaConvert → Jobs; SQS |
| [Migration](../runbooks/session-stg-check-release.md#migration-của-release) | Job PreSync đặt `lock_timeout` trên RDS | mỗi service một bản ghi `migration settings` có `lock_timeout` `2s` | CloudWatch Logs Insights, `/svp/stg/otel` |
| [Xác thực qua CloudFront](../runbooks/session-stg-check-release.md#xác-thực-qua-cloudfront) | Header bảo mật, chặn mật khẩu phổ biến, token ngắn hạn | `401` có `no-store`; `400` `PASSWORD_BLOCKLISTED`; `201`, `expires_at` cách ~15 phút | terminal, trình duyệt |
| [Image `dlq-replay`](../runbooks/session-stg-check-release.md#image-của-release-dlq-replay-ở-ecr) | Image phát hành đã ở ECR của account | digest `sha256:…` hai lần, giờ đẩy | ECR → repo phát hành |
| [Service mesh](../runbooks/session-stg-check-platform.md#service-mesh) | Istio ambient trên mọi node, mTLS STRICT | istiod, istio-cni, ztunnel đủ mọi node; pod `svp` redirection `enabled` | `kubectl` |
| [Bảo vệ của account](../runbooks/session-stg-check-security.md#bảo-vệ-của-account-guardduty-flow-log-log-waf-quét-malware) (≥ 15 phút sau bước 15) | GuardDuty Runtime, flow log, log WAF, quét malware | add-on `ACTIVE`, coverage `HEALTHY`; flow log `ACTIVE`; log WAF che `authorization`, `cookie`; tag `NO_THREATS_FOUND` | GuardDuty → Runtime coverage; bucket của `svp-log-archive` |
| [Uptime](../runbooks/session-stg-check-edge-media.md#uptime-probe-và-cảnh-báo) (≥ 30 phút sau `edge-healthy`) | Probe công khai qua CloudFront xanh suốt 30 phút | `probe_success`, `min_over_time` bằng `1`; không cảnh báo uptime | truy vấn AMP |
| [Finding bảo mật](../runbooks/session-stg-drills.md#finding-bảo-mật-của-buổi-sau-bước-19-trước-bước-20) | Không finding mới trước khi gỡ (gỡ xong thì finding control của tài nguyên mất) | buổi không diễn tập: phần bản copy in `note  svp-stg-copy: no restore-drill-points.tsv …`; GuardDuty không finding | GuardDuty → Findings ở hai region |

### 9. Gỡ trong cluster và root gitops

- **Làm gì:** [bước 20](../runbooks/session-stg-teardown.md#20-gỡ-trong-cluster-trước-destroy) `pre-destroy.sh`, theo thứ tự: xoá
  ApplicationSet và Application gốc; xoá luật, Alertmanager ở AMP qua ACK khi controller còn chạy; gỡ workload theo wave từ cao xuống; huỷ
  job MediaConvert dở; gỡ Gateway và TargetGroupBinding; xoá PVC rồi chờ volume EBS mất; xoá NodePool rồi chờ hết node Karpenter (tối đa 15
  phút). [Bước 21–22](../runbooks/session-stg-teardown.md#2122-gỡ-root-gitops) plan destroy, đọc, destroy root gitops; rồi đóng tunnel.
- **Vì sao:** target trong target group, volume EBS, instance Karpenter, luật AMP do controller trong cluster tạo, Terraform không biết.
  Gỡ chúng khi controller còn chạy; để sót thì chúng tính tiền, hay giữ ENI và security group làm destroy root env kẹt.
- **AWS:** account trở về chỉ còn thứ của Terraform: không instance Karpenter, không volume của PVC, không rule groups namespace ở AMP.
- **Output đúng:** `ok ready for: aws/scripts/tf.sh stg gitops plan --destroy`, mốc `pre-destroy-done` (~15 phút ở buổi đo); `Plan: 0 to
  add, 0 to change, 5 to destroy`, `Apply complete! Resources: 0 added, 0 changed, 5 destroyed.` (47 s).
- **Xem ở đâu:** EC2 → Instances (không còn instance mang tag `karpenter.sh/nodepool`), EC2 → Volumes; AMP → Rules management rỗng.

### 10. Gỡ env

- **Làm gì:** [bước 23–27](../runbooks/session-stg-teardown.md#2327-gỡ-root-env): bước 23, 24 in `skip` (stg không có bảo vệ cần nhấc;
  prd có); [bước 25](../runbooks/session-stg-teardown.md#bước-25-xoá-backup-của-buổi) xoá backup của buổi; bước 26 plan destroy và đọc
  file text; bước 27 destroy đúng file đó.
- **Vì sao:** bước 25 không bao giờ bỏ: nó gỡ tag `Backup`, chờ job, chỉ xoá recovery point đã có bản copy ở account `svp-backup`, rồi ghi
  mốc `backup-drained`; thiếu mốc đó `tf.sh` từ chối destroy. Đọc plan destroy để chắc nó không chạm bucket `svp-tfstate` hay
  `aws_route53_zone` (của baseline, root khác).
- **AWS:** destroy gỡ edge theo tham chiếu (bản ghi DNS, distribution phải tắt rồi chờ `Deployed` trước khi xoá, VPC origin, ALB, cert),
  MSK, ElastiCache, RDS, EKS, mạng. KMS key của root vào `PendingDeletion`, không tính phí lúc chờ
  ([ADR-0087](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0087-kms-key-consolidation.md) §6).
- **Output đúng:** hai dòng `skip`; mốc `backup-drained`; `Plan: 0 to add, 0 to change, N to destroy`; `Apply complete! … N destroyed.`
  với hai dòng `Destruction complete after …` của MSK, ElastiCache. Buổi đo: 394 tài nguyên trong ~17 phút, hạn là 50 phút.
- **Xem ở đâu:** CloudFront (distribution `Disabled` rồi mất), Amazon MSK, ElastiCache, EKS: không còn tài nguyên `svp-stg`.

### 11. Đóng tính năng và quét sót

- **Làm gì:** [bước 28–29](../runbooks/session-stg-teardown.md#2829-root-account-đóng-tính-năng-của-buổi) như pha 3 theo chiều ngược
  (cờ `off`: `ok no session feature …`); [bước 30–31](../runbooks/session-stg-teardown.md#3031-quét-sót) `sweep.sh stg` rồi `sweep.sh
  mgmt`, cùng một lệnh đọc gói CloudFront còn lại.
- **Vì sao:** Terraform chỉ biết state của nó; `sweep.sh` liệt kê mọi tài nguyên tag `Project=svp`, tag Kubernetes đặt hay tên `svp-*`, tách
  thứ baseline giữ (`kept`), key chờ xoá (`pending deletion`) và đồ sót (`FAIL <loại>: N left` kèm lệnh xoá). Quên gỡ một ngày tốn khoảng
  60 USD, budget báo trễ khoảng một ngày.
- **AWS:** account stg chỉ còn baseline: bucket và key state, zone, ECR, workspace AMP, log group `/svp/stg/otel`, vault `svp-stg` rỗng.
- **Output đúng:** `ok nothing left in account … but what it keeps` ở **cả hai lượt** (exit 0); danh sách gói CloudFront là `[]`. Buổi
  chỉ xong lúc này.

## Các dịch vụ và cách svp dùng

Chương này không thêm dịch vụ nào; mục này là các chỗ quan sát của buổi: xem gì, ở đâu, mỗi chỗ trả lời câu hỏi nào.

### Console AWS

- **Làm gì:** xem trạng thái tài nguyên mà script chỉ in một dòng. Đăng nhập qua IAM Identity Center, account `svp-stg`, permission set
  `SvpAdmin` (hay `SvpReadOnly` khi chỉ xem); chọn region `ap-southeast-1` trừ dịch vụ toàn cục.
- **Ở svp:**

| Muốn xem | Region | Vào đâu | Pha |
| --- | --- | --- | --- |
| Cluster, node group, node Karpenter | `ap-southeast-1` | EKS → Clusters → `svp-stg` → Compute | 4, 7 |
| MSK đang dựng, đang gỡ | `ap-southeast-1` | Amazon MSK → Clusters | 4, 10 |
| Ba distribution và web ACL | toàn cục; WAF chọn Global (CloudFront) | CloudFront → Distributions; WAF & Shield → Web ACLs | 4, 10 |
| Target của Envoy sau ALB edge | `ap-southeast-1` | EC2 → Target groups → `svp-stg-envoy` → Targets | 7 |
| Entry secret | `ap-southeast-1` | Secrets Manager → Secrets, lọc `svp/stg/` | 5 |
| Luật, Alertmanager của AMP | `ap-southeast-1` | Amazon Managed Service for Prometheus → workspace `svp-stg` → Rules management, Alert manager | 7, 8, 9 |
| Bastion của tunnel | `ap-southeast-1` | Systems Manager → Fleet Manager (Ping `Online`); EC2 → instance → Monitoring | 5 |
| Coverage Runtime Monitoring | `ap-southeast-1` | GuardDuty → Runtime coverage → EKS clusters | 8 |

- **Phí theo:** không có phí xem.
- **Cố ý tắt:** không thao tác ghi nào trên console trong buổi: mọi thay đổi đi qua Terraform hay script, để `sweep.sh` và state khớp nhau.

### Argo CD UI

- **Làm gì:** cây của mỗi Application: resource nào Synced, Healthy, Progressing, Degraded, Missing; Application nào đang chờ wave nào.
  Argo CD v3 không giữ health từng resource trong `.status.resources` của Application (trường đó chỉ còn sync), nên `kubectl get
  applications` chỉ cho health của cả Application: health từng resource xem ở cây của UI (lọc **Health**) hay hỏi thẳng resource đó.
- **Ở svp:** port-forward `svc/argocd-server` ở terminal thứ ba, qua tunnel; đăng nhập `admin`, mật khẩu đọc từ Secret
  `argocd-initial-admin-secret` vào clipboard, không in ([Xem Argo CD trong lúc
  chờ](../runbooks/session-stg-deploy.md#xem-argo-cd-trong-lúc-chờ)). Port-forward đi chung phiên SSM với script: tunnel rớt thì nó chết
  theo, nên chỉ mở lúc cần xem.
- **Phí theo:** không có phí; pod Argo CD chạy trên node của buổi.
- **Cố ý tắt:** không SSO, không HTTPRoute hay LoadBalancer cho UI (chương 13).

### `kubectl` qua context `svp-stg`

- **Làm gì:** đọc thẳng object mà UI tóm tắt: cột wave, sync, health của mọi Application; pod không `Running`; sự kiện của pod `Pending`
  (taint, thiếu CPU); `describe` một CR của ACK hay TargetGroupBinding.
- **Ở svp:** context `svp-stg` do bước 11 ghi, server `https://127.0.0.1:6444`; mọi lệnh ghi profile `anhnv-stg` và `--context svp-stg`.
  Lệnh mẫu ở mục [Xem Argo CD trong lúc chờ](../runbooks/session-stg-deploy.md#xem-argo-cd-trong-lúc-chờ).
- **Cố ý tắt:** không sửa object bằng tay khi Argo CD quản nó: `selfHeal` áp lại bản của git; ngoại lệ có chủ đích nằm trong runbook (xoá CR
  của ACK ở mục [Kiểm tra và vận hành](#kiểm-tra-và-vận-hành)).

### Amazon CloudWatch

- **Làm gì:** log của ứng dụng và Job (log group `/svp/stg/otel`, đọc bằng Logs Insights), alarm `svp-stg-*` của dịch vụ managed, metric của
  EC2 (bastion: `CPUCreditBalance` cho biết `t4g.nano` có bị bóp CPU không).
- **Ở svp:** log group, workspace AMP thuộc `aws/accounts/stg`, sống qua `destroy`, nên đọc được cả sau khi gỡ env; alarm thuộc root env.
- **Phí theo:** GB nạp và GB-tháng lưu của log; alarm-tháng (chương 15).

### Mốc `timeline.tsv`

- **Làm gì:** mỗi script ghi mốc UTC của việc nó xong vào `timeline.tsv` của thư mục buổi (ví dụ `session-start`, `env-apply-end`,
  `edge-healthy`, `env-destroy-end`); danh sách đủ ở [Mở terminal của runbook buổi](../runbooks/session-stg.md#mở-terminal) (đoạn "Thư mục
  buổi chứa").
- **Ở svp:** ba việc. Số đo: phút giữa hai mốc là thời gian của pha (số của phụ lục ADR-0084 lấy từ đây). Chạy tiếp: `session.sh` đọc mốc
  cuối và chạy từ bước đỏ. Chặn sai thứ tự: `tf.sh` từ chối plan destroy root gitops khi thiếu `pre-destroy-done`, root env khi thiếu
  `gitops-destroy-end` hay mốc cuối không phải `backup-drained`. Phép kiểm Uptime đếm 30 phút từ `edge-healthy`, không từ
  `svp-root-healthy`.
- **Cố ý tắt:** thư mục buổi không vào git (`.session/` bỏ qua): plan có tên miền, IP thật.

## Chi phí

Buổi đường lõi đo được **5,46 USD** theo Cost Explorer (cột "stg buổi đo" của chương [15. Chi phí](15-cost.md#chi-phí), không gồm KMS và
thuế), so với ước ~11,3–11,6 USD cho một buổi 4 giờ. Lệch vì buổi đo ngắn hơn (MSK chạy khoảng 3 giờ), tải nhẹ và AMP nằm trong
hạn mức mẫu miễn phí chung của tổ chức; đoạn "Đo và ước" của chương 15 tách từng phần.

- **Tính từ đâu tới đâu:** từ bước 9 (apply root env) tới khi destroy root env xong; MSK là khoản lớn nhất theo giờ ở stg. Apply đỏ giữa
  chừng vẫn tính tiền cho phần đã dựng, nên lỗi apply là lỗi tốn tiền.
- **Quên gỡ:** khoảng 60 USD một ngày cho stg; budget và Cost Anomaly Detection báo trễ khoảng một ngày. Vì thế buổi chỉ xong khi hai lượt
  `sweep.sh` cùng exit 0.
- **Phí giữ giữa các buổi:** không do buổi tạo; đo được khoảng 0,68 USD mỗi ngày cho cả tổ chức (bảng phí giữ của chương 15).

Bảng theo dịch vụ, đơn vị tính và nguồn của từng số nằm ở chương 15; chương này không chép lại.

## Kiểm tra và vận hành

Lỗi đã gặp ở một buổi stg chạy thật, viết theo hiện trạng: mỗi lỗi có triệu chứng thấy được, nguyên nhân, cách gỡ khi gặp (mục runbook có
bẫy đó) và chỗ trong code, check hay ADR giữ nó không lặp. Lỗi chung của mọi bước (đọc dòng `FAIL`, sửa, chạy lại đúng bước đó) ở [Khi một
bước đỏ](../runbooks/session-stg.md#khi-một-bước-đỏ); destroy kẹt ở [Destroy kẹt](../runbooks/session-stg.md#destroy-kẹt).

### Deadlock wave và taint Istio

- **Triệu chứng:** ở pha 7, pod Envoy của Gateway `svp` `Pending` lâu với `untolerated taint {cni.istio.io/not-ready}`, Gateway
  `Programmed=False` (`NoResources`), `svp-apps` báo `waiting for healthy state of Application/svp-cluster`; bước 15 không qua.
- **Nguyên nhân:** vòng chờ giữa wave và taint. `svp-cluster` (wave 1) chứa Gateway `svp`; trên EKS pod Envoy chỉ lên node Karpenter; node
  Karpenter đăng ký với startup taint `cni.istio.io/not-ready`, istiod chỉ gỡ taint khi istio-cni và ztunnel Ready trên node. Istio ở wave
  sau `svp-cluster` thì chờ nó Healthy, `svp-cluster` chờ Envoy, Envoy chờ taint. k3d không có Karpenter và taint nên không lộ.
- **Cách gỡ:** bốn release Istio cùng wave 1 với `svp-cluster`, nên taint tự gỡ trong lúc `svp-cluster` còn chờ. Pod còn `Pending` lâu với
  taint đó: không gỡ taint bằng `kubectl taint` (pod lên node trước istio-cni thì chạy ngoài mesh); đọc DaemonSet `istio-cni-node`,
  `ztunnel` và Application của chúng theo bẫy của mục [Xem Argo CD trong lúc
  chờ](../runbooks/session-stg-deploy.md#xem-argo-cd-trong-lúc-chờ).
- **Chỗ giữ nó không lặp:** `argocd/apps/components.json` của `svp-gitops` (Istio wave 1); luật `waves.rego` ở
  `deploy/ci/gitops-tree-policies/` của svp-backend, chạy trong `make helm-check` và CI: component gắn lên node Karpenter có wave nhỏ hơn
  wave của istiod, istio-cni, ztunnel là đỏ;
  [ADR-0083](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0083-istio-wave-eks.md).

### Tunnel SSM rớt

- **Triệu chứng:** `kubectl` hay script báo `EOF` rồi `TLS handshake timeout` tới `127.0.0.1:6444` trong khi cổng vẫn nghe; hay terminal
  tunnel đã thoát, treo ở `Starting session with SessionId` mà không tới `Port 6444 opened`; port-forward của Argo CD UI chết theo. Hai
  kiểu: rớt nhiều lần cách nhau không đều (khoảng 8 tới 27 phút); hay rớt một lần khoảng 20 phút sau khi mở, dù API vẫn có traffic qua
  tunnel.
- **Nguyên nhân:** kiểu đầu là Session Manager plugin cũ (1.2.536) trên máy người học; plugin in cảnh báo outdated khi mở phiên. Bastion
  `t4g.nano` bị nghi trước rồi loại: SSM agent `Online`, status check đạt, `CPUCreditBalance` tăng (không bị bóp CPU). Kiểu sau khớp idle
  timeout mặc định 20 phút của Session Manager: [timer chỉ reset theo input phía
  client](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-preferences-timeout.html) (phím, đổi cỡ cửa sổ, nối lại
  phiên), tài liệu không nói traffic qua cổng có tính không, và [phiên hết idle timeout thì kênh
  đóng](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-end.html), còn plugin vẫn giữ
  cổng local. Session document kiểu `Port` không có cách đặt idle timeout riêng theo tài liệu (document đặt preferences phải là
  `Standard_Stream`); preferences của account áp mọi phiên và tối đa 60 phút, vẫn ngắn hơn một buổi.
- **Cách gỡ:** tunnel mở bằng `aws/scripts/tunnel.sh stg`, script tự mở lại phiên khi API không trả lời; `bootstrap.sh stg wait` tự hỏi
  lại API, bước khác dừng với `FAIL no tunnel …` thì chờ dòng `session started` mới ở terminal tunnel rồi chạy lại đúng bước đó;
  port-forward chỉ mở lúc cần ([Tunnel tới API](../runbooks/session-stg-deploy.md#tunnel-tới-api-sau-bước-9-trước-bước-11)).
- **Chỗ giữ nó không lặp:** `preflight.sh plugin` từ chối plugin dưới 1.2.896, chạy đầu tiên trong `session.sh up` (điều kiện 3 của
  runbook; [`operations.md`](../reference/operations.md#preflightsh-plugin)). `tunnel.sh` hỏi API mỗi 30 giây và mở lại phiên;
  `need_tunnel` của `lib.sh` coi tunnel sống chỉ khi API trả lời HTTP, không chỉ khi cổng nghe; `session.sh up` nhắc mở `tunnel.sh` ngay
  sau `tf.sh stg env apply` ([`operations.md`](../reference/operations.md#tunnelsh)).

### AMP mã hoá CMK: mọi role chạm AMP cần KMS qua `aps`

- **Triệu chứng:** OpenCost `CrashLoopBackOff` với query AMP `403` `kms:Decrypt`, `svp-root` Degraded nên bước 15 không qua; Prometheus
  agent `remote_write` `403` `kms:GenerateDataKey`, Collector `Exporting failed. Dropping data`: AMP không nhận metric nào; controller ACK
  `CreateRuleGroupsNamespace`, `CreateAlertManagerDefinition` `403` `You do not have permission to call KMS on specified KMS key`: không
  luật, không Alertmanager, đường cảnh báo không có.
- **Nguyên nhân:** workspace AMP mã hoá bằng CMK, và AMP dùng key bằng quyền của người gọi. Key policy cho principal của account dùng key
  qua AMP khi IAM cho phép, nhưng role Pod Identity nào không có `kms:GenerateDataKey` (ghi) hay `kms:Decrypt` (đọc) với điều kiện
  `kms:ViaService` là `aps.<region>.amazonaws.com` thì bị từ chối: role ghi, role đọc, role quản luật đều cần. CMK đó không giữ ai trong
  account khỏi dữ liệu: role nào được `aps:*` cũng phải được cấp KMS theo.
- **Cách gỡ:** workspace AMP của svp dùng key AWS sở hữu, nên lỗi này không còn đường xảy ra ở svp; nó vẫn đúng với mọi workspace AMP mã hoá
  bằng CMK: cấp mỗi role chạm AMP quyền KMS qua `aps`. Workspace tạo với CMK không đổi key được; bỏ CMK là tạo workspace mới, mất lịch sử
  metric ([`kms-consolidation.md`](../runbooks/kms-consolidation.md), điều kiện 12 của [runbook
  buổi](../runbooks/session-stg.md#điều-kiện-trước)).
- **Chỗ giữ nó không lặp:** [ADR-0087](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0087-kms-key-consolidation.md) §4:
  workspace dùng key AWS sở hữu (`aws/modules/observability/metrics.tf`); test của `aws/modules/eks` kiểm không role workload, node nào có
  hành động `kms:`.

### ACK trả `409` sau một lỗi quyền đã sửa

- **Triệu chứng:** sau khi quyền KMS đã đủ, Alertmanager definition `ACTIVE` nhưng rule groups namespace vẫn không có ở AMP; `kubectl
  describe` CR `RuleGroupsNamespace` nêu `409` `In-flight idempotent request already exists`; restart controller ACK không gỡ.
- **Nguyên nhân:** controller ACK gửi lại client token (khoá idempotency) của các lần gọi đã lỗi, AMP coi đó là request cũ còn dở và từ chối
  mãi.
- **Cách gỡ:** xoá CR đó; Argo CD (`selfHeal` của `svp-observability`) tạo lại nó, controller gửi request mới, namespace ở AMP `CREATING`
  rồi `ACTIVE`. Không xoá namespace ở AMP bằng tay ([managed
  (d)](../runbooks/session-stg-check-managed.md#nền-tảng-managed-d-luật-cảnh-báo-trên-amp)).
- **Chỗ giữ nó không lặp:** gốc của nó, lỗi quyền KMS, không còn đường xảy ra (ADR-0087); bẫy ghi ở mục managed (d) và bảng Khi một bước đỏ
  của runbook. Không check offline nào bắt cách gỡ này.

### Gỡ root gitops: 5 tài nguyên, ít hơn số đã tạo

- **Triệu chứng:** plan destroy của root gitops ra `0 to add, 0 to change, 5 to destroy`, trong khi apply ở bước 14 tạo 15 tài nguyên.
- **Nguyên nhân:** không phải lỗi. Namespace dự án do root gitops tạo trước Argo CD (để nhãn Pod Security có trước pod đầu tiên) cũng được
  chart `svp-cluster` quản; khi bước 20 xoá Application `svp-cluster`, Argo CD prune chúng, và refresh của plan thấy chúng đã mất nên bỏ
  khỏi state. Còn lại: ba `helm_release`, namespace `argocd`, Secret `in-cluster`.
- **Cách gỡ:** đọc danh sách trong file text; chỉ dừng khi có thứ ngoài các loại trên
  ([21–22](../runbooks/session-stg-teardown.md#2122-gỡ-root-gitops)).
- **Chỗ giữ nó không lặp:** dòng Mong đợi của bước 21–22 ghi `5 to destroy` và lý do, nên một số khác 5 mới là tín hiệu.

### Query PromQL ký SigV4 trả `403`

- **Triệu chứng:** ở phép kiểm Uptime, query số ngày tới hạn cert qua hàm `amp_get` (`curl --aws-sigv4`) trả `403`, trong khi query khác
  cùng hàm chạy được.
- **Nguyên nhân:** query có khoảng trắng và `/` (phép chia giây ra ngày); chuỗi query curl gửi đi không khớp chuỗi nó đã ký, nên AMP từ chối
  chữ ký.
- **Cách gỡ:** viết query liền, không khoảng trắng, không phép chia; đổi giây ra ngày sau khi có kết quả
  ([Uptime](../runbooks/session-stg-check-edge-media.md#uptime-probe-và-cảnh-báo)).
- **Chỗ giữ nó không lặp:** query của mục Uptime viết liền, kèm câu nêu lý do; dòng cùng tên ở bảng Khi một bước đỏ của runbook. Không check
  offline nào bắt query viết sai.

### Lỗi khác của buổi

Mỗi lỗi một dòng. Lỗi của code ở apply root env không sửa bằng plan lại: sửa bằng PR, rồi plan, apply lại (phần đã dựng vẫn tính tiền).

| Triệu chứng | Nguyên nhân | Cách gỡ | Chỗ giữ nó không lặp |
| --- | --- | --- | --- |
| Apply env đỏ: `LimitExceeded … PolicySize: 6144` ở policy controller của Karpenter | Managed policy tối đa 6 144 ký tự; inline policy của role tới 10 240 | Policy thành inline, cùng quyền | `enable_inline_policy = true` ở `aws/modules/eks/karpenter.tf`; run `iam_policy_size` của test module `eks` |
| Apply env đỏ: `Unsupported InstanceType specified` ở `CreateCluster` MSK với `kafka.t3.small`, Kafka `4.1.x.kraft` | API không nhận T3 cho KRaft, dù trang cỡ broker còn liệt kê nó | Broker Standard họ m5, m7g, m8g | `msk_broker_instance_type = "kafka.m7g.large"` ở `aws/envs/stg/stg.tfvars`, validation của module `msk`; [ADR-0084](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0084-stg-msk-media-sizing.md) §1 |
| Apply env đỏ: web ACL `svp-stg-media` "not eligible for this subscription tier" ở gói CloudFront Free | Gói Free từ chối web ACL này; nguyên nhân chưa chứng minh (log WAF hay cách đếm nhóm luật managed) | Media trả theo dùng như prd | `media_flat_rate_free = false` ở `stg.tfvars`; ADR-0084 §3, §4 |
| Apply env đỏ: `Minimum capacity cannot be greater than 1` ở autoscaling storage của MSK | Application Auto Scaling chỉ nhận sàn 1 cho `kafka:broker-storage:VolumeSize` | Sàn 1; volume giữ cỡ lúc tạo, không thu nhỏ | `min_capacity = 1` ở `aws/modules/msk/main.tf`; ADR-0084 §2 |
| Apply env đỏ: `InvalidSecretArn` ở association SCRAM của MSK | MSK đọc từng secret bằng `kafka.amazonaws.com` trước khi gắn, mà secret không có resource policy cho nó | Mỗi secret một resource policy, association chờ policy | `aws_secretsmanager_secret_policy.scram` ở `aws/modules/msk/main.tf`, test của module `msk` |
| Lượt apply sau báo `already associated` (`ConflictException`) ở association SCRAM | Lượt đỏ trước đã gắn một phần secret nhưng state chưa có association | Import association vào state, plan lại (cập nhật tại chỗ), apply | Bảng "Lỗi apply đã biết" của [bước 6–10](../runbooks/session-stg-deploy.md#610-root-env-init-khoá-ký-plan-lưu-file-đọc-apply-file-đó-kích-hoạt-khoá-ký) |
| Lệnh tự gõ dựng ARN hay đường dẫn sai mà không báo lỗi | zsh đọc `:c`, `:s`, `:h` sau tên biến là modifier và ăn mất phần đó | Viết tên biến trong ngoặc nhọn trước dấu `:` | `make docs-check` của svp-infra và svp-backend báo cách viết đó trong khối code ([Mở terminal](../runbooks/session-stg.md#mở-terminal)) |
| Plan root gitops đỏ: `no cached repo found` ở `helm_release.argocd` | Provider Helm đọc cấu hình repo Helm của máy, một repo ở đó mất cache | Cấu hình Helm riêng cho buổi | `tf.sh` đặt `HELM_REPOSITORY_CONFIG`, `HELM_REPOSITORY_CACHE` trong thư mục buổi ([`operations.md`](../reference/operations.md#tfsh)) |
| Làm nóng cache: `FAIL` ở `readiness-checker:latest` của Kyverno, digest ECR khác digest ghim | Image của pod `helm test`; Argo CD không chạy hook test, upstream dời tag `latest` | Không chặn buổi | `image-list.sh` của svp-backend bỏ image của pod hook test |
| Add-on GuardDuty `DEGRADED`, pod agent `Pending` với `Insufficient cpu … preemptionPolicy=Never`, coverage `UNHEALTHY` | Node Karpenter đầy CPU; PriorityClass mặc định không preempt ai | PriorityClass cao của add-on | `configuration_values` `priorityClassName` ở `aws/modules/eks/addons.tf`, test `guardduty.tftest.hcl` |
| Log Job `<release>-migrate` không đọc được (`timed out waiting for the condition`), không bản ghi `migration settings` | Pod Job đã mất; lệnh `migrate` không gửi log tới Collector | Đọc CloudWatch Logs `/svp/stg/otel` | `migrate` của svp-backend gửi log qua OTLP và flush trước khi thoát; [Migration](../runbooks/session-stg-check-release.md#migration-của-release) đọc từ CloudWatch |
| Plan lần hai của env còn `change` ở `access_string` của user ElastiCache và `apply_method` của `rds.force_ssl` | AWS lưu dạng khác dạng code viết (`db=` dời về cuối; `pending-reboot`) | Code viết đúng dạng AWS lưu | `aws/modules/elasticache/main.tf`, `aws/modules/rds/main.tf` |

## Thiết kế và đánh đổi

### Buổi thay vì env chạy liên tục

Env stg chạy liên tục tốn khoảng 1 440 USD mỗi tháng, bằng phần theo giờ của khoảng 145 buổi (chương 15, [Mô hình buổi và
`sweep.sh`](15-cost.md#mô-hình-buổi-và-sweepsh)). Lộ trình cần vài buổi mỗi tháng, nên env chỉ sống trong buổi. Cái giá: mỗi buổi trả thời
gian chờ dựng và gỡ (MSK riêng đã gần 25 phút), chuỗi bước phải có thứ tự cứng và mốc để chạy tiếp, và lỗi chỉ lộ trên API thật lộ ở giữa
một buổi đang tính tiền, như năm lỗi apply ở bảng trên. Phần sống lâu (state, zone, ECR, AMP, vault) nằm ở baseline để buổi sau dựng nhanh
và dữ liệu đo không mất.

### API EKS chỉ qua tunnel

Endpoint công khai giới hạn CIDR vẫn là một cổng mở ra Internet và cần IP của người học trong file; tunnel Session Manager không cần cả
hai. Cái giá thấy rõ trong buổi: một instance bastion, một terminal phải giữ, và tunnel là điểm hỏng chung của mọi lệnh tới cluster (lỗi
plugin cũ ở trên). Chương 09, [API chỉ qua tunnel](09-envs-network.md#api-chỉ-qua-tunnel).

### Ranh giới Terraform và Argo CD

Terraform dựng account, mạng, cluster và Argo CD; Argo CD dựng mọi thứ trong cluster từ git. Ranh giới này quyết định thứ tự gỡ: thứ
controller trong cluster tạo trong account phải gỡ khi controller còn chạy (pha 9), trước khi Terraform gỡ cluster. Nó cũng giải thích số 5
của plan destroy root gitops: thứ hai bên cùng quản thì bên prune trước thắng. Chương 13, [Ranh giới Terraform và Argo
CD](13-gitops.md#ranh-giới-terraform-và-argo-cd); node và Karpenter ở chương 10, [Node hệ thống và
Karpenter](10-eks.md#node-hệ-thống-và-karpenter).

| Lựa chọn của svp | Cái giá | Phương án khác | Khi nào chọn nó |
| --- | --- | --- | --- |
| Env dựng và gỡ mỗi buổi | Chờ dựng, gỡ mỗi buổi; lỗi API lộ khi đang tính tiền | Env sống lâu, thu về 0 ngoài giờ (AWS Instance Scheduler) | Cần env sẵn sàng bất cứ lúc nào |
| Plan lưu file, đọc bản text, apply đúng file | Thêm một bước đọc mỗi root | `terraform apply` hỏi `yes` trên plan tại chỗ | Một người, thay đổi nhỏ, không cần bằng chứng |
| Thứ tự gỡ cứng, giữ bằng mốc của `timeline.tsv` | Mốc thiếu là phải chạy lại bước trước | `terraform destroy` thẳng root env | Không có gì ngoài state (không controller tạo tài nguyên) |
| Quét sót bằng `sweep.sh` ở hai account | Phải giữ danh sách loại tài nguyên trong script | AWS Resource Explorer, Config | Nhiều account, cần kho tài nguyên thường trực |
| Phép kiểm `lõi` mặc định, `chuẩn ngành` chọn bật | Mỗi buổi chỉ chứng minh luồng chính | Chạy đủ mọi phép mỗi buổi | Buổi trước một lần phát hành lớn |
| Tunnel SSM tới endpoint private | Thêm bastion, tunnel là điểm hỏng chung | Endpoint công khai giới hạn CIDR; Client VPN | Nhiều người vận hành, đã có mạng riêng |

## Liên hệ đề SAP

- "Task 5.1: Design infrastructure as code." Một buổi là ba root áp theo thứ tự và gỡ theo thứ tự ngược, có mốc chặn sai thứ tự.
- "Skill 5.1.1: Implement infrastructure as code by using declarative and imperative approaches (for example, AWS CloudFormation, AWS
  CDK)." Plan lưu file, đọc bản text, apply đúng file; Argo CD dựng phần trong cluster theo wave.
- "Skill 1.1.6: Design container orchestration for microservices by using managed services (for example, Amazon EKS, Amazon ECS, AWS
  Fargate)." Pha 7: node group hệ thống, Karpenter, startup taint của Istio và thứ tự wave.
- "Skill 2.2.1: Implement encryption at rest by using customer managed keys and automatic key rotation (for example, by using AWS KMS)."
  Lỗi KMS của AMP: CMK buộc mọi người gọi có quyền KMS qua dịch vụ; ADR-0087 chọn key AWS sở hữu ở chỗ CMK không vạch ranh giới nào.
- "Skill 2.1.3: Design least-privilege access controls such as cross-account access and temporary credentials (for example, by using IAM
  roles, IAM policies, permissions boundaries, external IDs, session policies, attribute-based access control [ABAC])." Một lần SSO cho tám
  profile, role Pod Identity theo workload, tunnel Session Manager thay khoá SSH.
- "Skill 5.3.4: Configure alerting solutions (for example, by using CloudWatch alarms, Amazon SNS, AWS Systems Manager)." Phép kiểm alarm
  tới email và luật, Alertmanager trên AMP.
- "Skill 3.1.1: Select appropriate purchase options based on usage patterns, including commitment-based and capacity-based options (for
  example, provisioned capacity, Reserved Instances, AWS Savings Plans, Spot Instances, On-Demand Instances)." Buổi vài giờ: node Spot cho
  workload, không cam kết.

| Tình huống trong đề | Chọn | Vì sao không chọn cái gần giống |
| --- | --- | --- |
| Quản trị viên chạy `kubectl` tới EKS có endpoint private, không mở cổng vào | Port forwarding của Session Manager tới instance trong VPC | Endpoint công khai giới hạn CIDR vẫn mở ra Internet; bastion SSH cần cổng 22 và khoá |
| Dịch vụ managed mã hoá bằng CMK, role gọi dịch vụ bị `AccessDenied` KMS | Cấp IAM `kms:*` cần thiết với điều kiện `kms:ViaService` của dịch vụ đó | Key policy một mình không đủ khi nó uỷ cho IAM của account; cấp `kms:*` không điều kiện quá rộng |
| Dữ liệu chỉ người trong account đọc, không chia sẻ chéo account, muốn bớt phí key | Key AWS sở hữu hay AWS quản lý của dịch vụ | CMK tính phí mỗi tháng và không thêm ranh giới khi mọi người gọi đều trong account |
| Env test dựng theo giờ, cần biết sau gỡ còn gì tính tiền | Tag nhất quán và quét theo tag sau destroy | Cost Explorer trễ khoảng một ngày; Budgets chỉ báo khi chạm ngưỡng |
| Pod hệ thống cần chỗ trên node đã đầy | PriorityClass cho phép preempt | Thêm node cố định tốn tiền cả khi không cần; PriorityClass mặc định không preempt |

## Đọc sâu

- Thứ tự bước, hạn, giới hạn và cờ: [`session-stg.md`](../runbooks/session-stg.md) (Điều kiện trước, Mở terminal, Giới hạn, Thứ tự, Khi
  một bước đỏ, Destroy kẹt, Kết thúc buổi).
- Từng pha: [`session-stg-deploy.md`](../runbooks/session-stg-deploy.md) (bước 1–15), năm trang phép kiểm
  [`release`](../runbooks/session-stg-check-release.md), [`platform`](../runbooks/session-stg-check-platform.md),
  [`security`](../runbooks/session-stg-check-security.md), [`edge-media`](../runbooks/session-stg-check-edge-media.md),
  [`managed`](../runbooks/session-stg-check-managed.md), [`session-stg-drills.md`](../runbooks/session-stg-drills.md) (finding),
  [`session-stg-teardown.md`](../runbooks/session-stg-teardown.md) (bước 20–31).
- Script của buổi, việc của mỗi script và mốc nó ghi: [`scripts.md`](../reference/scripts.md).
- [Tutorial k3d](https://github.com/anhnvcoder/svp-backend/blob/main/docs/tutorials/k3d-gitops.md) của svp-backend: tự làm đường GitOps
  trên máy không tốn tiền (Argo CD, wave, chart, mesh), bảng bước trên stg ứng với bước trên k3d.
- [ADR-0083](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0083-istio-wave-eks.md): Istio cùng wave 1 với `svp-cluster`,
  luật wave của startup taint.
- [ADR-0084](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0084-stg-msk-media-sizing.md) và [phụ
  lục](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/appendix/0084-stg-msk-media-sizing.md): MSK stg `kafka.m7g.large`,
  media stg trả theo dùng, lỗi nguyên văn, số đo buổi.
- [ADR-0087](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0087-kms-key-consolidation.md): CMK chỉ ở chỗ cần khả năng mà key
  của AWS không có; workspace AMP dùng key AWS sở hữu.
