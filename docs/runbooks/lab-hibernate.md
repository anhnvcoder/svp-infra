# Runbook: ngủ đông sâu, gỡ mọi thứ tính tiền và giữ tổ chức

[Mục lục](README.md)

> **Tóm tắt**
>
> - **Làm gì:** gỡ mọi thứ còn tính tiền giữa các buổi (baseline của hai account env, bản copy backup, GuardDuty, Security Hub CSPM,
>   Config, Inspector, KMS CMK, ECR, AMP, Secrets Manager, hosted zone, alarm), giữ tổ chức, IAM Identity Center, năm account thành
>   viên, state và log audit đang bị khoá; rồi dựng lại đúng thứ tự trước buổi kế.
> - **Vì sao không đóng account:** đóng account không đảo ngược, còn account không tài nguyên tốn 0 USD. Account giữ lại mang theo những
>   thứ khó lấy lại: quota vCPU đã được duyệt, xác minh CloudFront (case Support của từng account), profile SSO và secret GitHub
>   trỏ tới account id.
> - **Khi nào và bao lâu:** nghỉ dài giữa hai buổi (vài tháng). Gỡ mất một buổi tối; dựng lại mất khoảng một buổi tối cộng thời gian lan
>   truyền DNS (thường vài phút, có thể tới 48 giờ) và một lượt phát hành image.
> - **Phí còn lại:** khoảng 4 USD mỗi tháng thay vì phí giữ của [chương 15](../handbook/15-cost.md#chi-phí): ba KMS key và lưu trữ log
>   (bảng [Giữ lại và phí](#giữ-lại-và-phí)). Lệnh gỡ không tốn thêm; KMS key, secret chờ xoá không tính phí.

**Người học chạy mọi lệnh ở đây.** AI không chạy lệnh nào chạm account. Phần lớn bước gỡ là mục của
[`lab-teardown.md`](lab-teardown.md) chạy nguyên văn; trang này nói thứ tự, chỗ khác và phần gỡ một phần. Mọi lệnh chạy từ gốc repo
(`infra/`) trừ chỗ ghi `cd`. Mọi plan theo khuôn [Đọc plan an toàn](../reference/operations.md#đọc-plan-an-toàn): đọc file `.txt` rồi
mới apply đúng file `.tfplan` đó.

## Luồng

```mermaid
flowchart TD
  A["Điều kiện: không env, CI đã phát hành xanh"] --> B["aws/accounts/stg rồi prd: gỡ hẳn, DNSSEC lui trước"]
  B --> C["aws/backup: gỡ hẳn, mất bản copy"]
  C --> D["aws/baseline: gỡ recorder Config, key EBS"]
  D --> E["aws/security: gỡ hẳn"]
  E --> F["Console svp-security: tạm dừng GuardDuty của thành viên"]
  F --> G["aws/org: bỏ delegated admin GuardDuty, Security Hub, Inspector"]
  G --> H["Console svp-security: tắt GuardDuty, Security Hub CSPM của chính nó"]
  H --> I["aws/log-archive: gỡ key và bucket us-east-1"]
  I --> J["Kiểm cuối: sweep.sh, đọc account OU Security"]
  J --> K["Ngủ đông: còn tổ chức, state, log khoá"]
  K --> L["Dựng lại theo thứ tự lần đầu, phát hành image, một buổi stg, rồi prd"]
```

## Điều kiện trước

- [ ] **Không còn env:** buổi cuối đã gỡ theo runbook buổi, `sweep.sh <env>` và `sweep.sh mgmt` sạch; vault `svp-<env>` không còn recovery
  point (`restore-drill.sh <env> cleanup` đã chạy).
- [ ] **CI đã phát hành bản cuối:** mọi PR đang chờ của `svp-backend`, `svp-frontend`, `svp-gitops`, `svp-infra` đã merge và một lượt
  `images.yml` của `main` xanh. Sau khi gỡ, phát hành dừng tới khi dựng lại ([CI khi ngủ đông](#ci-khi-ngủ-đông)).
- [ ] **Key cũ không còn mã hoá gì:** bước 6 của [`kms-consolidation.md`](kms-consolidation.md#bước-6-kiểm-key-không-còn-ai-dùng) đã chạy,
  không volume hay snapshot nào dùng `alias/svp-ebs` ở stg, prd.
- [ ] **Lịch sử không còn cần:** finding của GuardDuty, Security Hub CSPM ở `svp-security`, bản copy backup, metric, log, span của hai env
  và image trong ECR (GHCR còn bản gốc) mất khi gỡ; tải về trước thứ muốn giữ.
- [ ] **Code trên `main`**, mọi root management đã `init` (`aws/scripts/tfvars.sh init`), biến năm account thành viên đã đặt
  (`eval "$(aws/scripts/accounts.sh)"`), profile chỉ đọc `anhnv-<env>-ro`, `anhnv-log-ro`, `anhnv-security-ro`, `anhnv-backup-ro` đăng
  nhập được (`aws/scripts/sso-profiles.sh check`).

## Mở terminal

Như [Mở terminal của `lab-teardown.md`](lab-teardown.md#mở-terminal): đăng nhập `anhnv-sso`, export `SVP_SESSION_DIR`, đối chiếu
account management trước lệnh ghi đầu tiên. Bước console ([(5)](#bước-5-tạm-dừng-guardduty-của-account-thành-viên),
[(7)](#bước-7-tắt-guardduty-security-hub-cspm-của-svp-security)) vào `svp-security` bằng **Switch role** từ console của management
(access portal, permission set của `anhnv-sso`): Account là `$SVP_AWS_SECURITY_ACCOUNT_ID`, Role là `OrganizationAccountAccessRole`.
Đây là role duy nhất SCP `svp-protect-baseline` miễn cho việc đổi GuardDuty, Security Hub
([`break-glass.md`, Đổi baseline bị SCP chặn](break-glass.md#đổi-baseline-bị-scp-chặn)); account của OU Security không có profile ghi
cho CLI.

## Gỡ

Ngược thứ tự áp, như [Thứ tự gỡ của `lab-teardown.md`](lab-teardown.md#thứ-tự-gỡ), nhưng dừng trước bước đóng account và giữ những root
mà tổ chức, state hay log khoá cần. Mỗi dòng xong mới sang dòng sau.

| Bước | Root hay nơi làm | Cách | Khác với `lab-teardown.md` |
| --- | --- | --- | --- |
| (1) | `aws/accounts/stg`, rồi `aws/accounts/prd` | Gỡ hẳn | Account giữ lại; dựng lại bằng `accounts-setup.md` |
| (2) | `aws/backup` | Gỡ hẳn | Account `svp-backup`, Backup policy giữ lại |
| (3) | `aws/baseline` | Một phần, `-target` | Giữ guardrail không tốn tiền: rule EventBridge, S3 Block Public Access, mã hoá EBS mặc định |
| (4) | `aws/security` | Gỡ hẳn | Như nhau |
| (5) | Console `svp-security` | Tay | Không có ở `lab-teardown.md`: account đóng thì detector mất theo |
| (6) | `aws/org` | Một phần, `-target` | Chỉ bỏ ba delegated admin; tổ chức, Identity Center, trail, policy giữ |
| (7) | Console `svp-security` | Tay | Không có ở `lab-teardown.md` |
| (8) | `aws/log-archive` | Một phần, `-target` | Giữ bucket trail, key `home` và mọi bucket home region |
| (9) | `sweep.sh`, profile chỉ đọc | Kiểm | — |

`aws/bootstrap` và `github/` không gỡ: bucket state của `aws/bootstrap` giữ state của mọi root management, nên lúc dựng lại các root đó
plan thẳng trên state cũ, chỉ đòi tạo phần đã gỡ, không import tay.

### Bước (1): `aws/accounts/<env>`

Làm trọn mục [`aws/accounts/<env>` của `lab-teardown.md`](lab-teardown.md#awsaccountsenv), stg trước rồi prd: bỏ uỷ quyền trước khi xoá
zone, state về local, gỡ bảo vệ bằng bản sửa local, xoá repo của pull-through cache, destroy, dọn X-Ray, dọn file local. Root này gỡ cả
ECR (repo phát hành, pull-through cache, secret của cache), AMP, log group, role CI, hosted zone, alarm, vault env và key của chúng.

- **DNSSEC của prd** (bước 1 của mục đó): zone cha của `aws.<domain>` là zone `<domain>` ở Cloudflare, ngoài code; zone
  `stg.aws.<domain>` có cha là zone prd (`delegated_subdomains` của `aws/accounts/prd/prd.auto.tfvars`). Thứ tự bắt buộc: gỡ stg, xoá
  `DS` `aws` ở Cloudflare, chờ TTL của nó, tắt ký ([đường lui của `edge-setup.md`](edge-setup.md#đường-lui), bước 1–3), xoá bốn `NS`
  `aws` ở Cloudflare, rồi mới tới destroy (gỡ zone, KSK) và lên lịch xoá key DNSSEC. Không làm bước 4 của đường lui (PR đổi `default`
  của `dnssec_signing`): lúc dựng lại zone ký ngay ở apply đầu.
- **Khác:** bỏ qua mọi câu nói về đóng account. Ở bước 11 (dọn file local) giữ `<env>.auto.tfvars` (giá trị cá nhân, không commit),
  chỉ xoá state local rỗng, `backend-<env>.hcl`, `local_override.tf`: lúc dựng lại `accounts-setup.md` tạo lại chúng và dùng lại file
  giá trị.
- **Bẫy:** secret `ecr-pullthroughcache/*` chờ xoá 30 ngày (không tính phí). Dựng lại sớm hơn thì xoá hẳn chúng theo bẫy ở bước 8 của
  mục đó.

### Bước (2): `aws/backup`

Làm trọn mục [`aws/backup` của `lab-teardown.md`](lab-teardown.md#awsbackup): mọi bản copy ở `svp-backup` bị xoá, kể cả bản còn trong hạn
lock, key `svp-backup-copy` chờ xoá 30 ngày.

- **Khác:** dừng ở bước 4 (hoàn tác sửa local). Account `svp-backup`, Backup policy và cài đặt cross-account của `aws/org` giữ nguyên:
  policy chỉ chọn RDS và bucket S3 mang tag `Backup` (`backup_policy_content` của
  [`org-policies`](../../aws/modules/org-policies/main.tf)), giữa các buổi không có cái nào nên không job nào chạy.

### Bước (3): `aws/baseline`, một phần

Gỡ recorder AWS Config của `svp-security` (account duy nhất có cờ `config_recording` `always` trong
[`aws/paid-features.json`](../../aws/paid-features.json)) và hai CMK EBS của stg, prd khi khối của chúng còn trong `ebs-key.tf`. Phần
còn lại của root không tốn tiền và giữ nguyên.

```sh
aws/scripts/check-account.sh mgmt
cd aws/baseline
AWS_PROFILE=anhnv-sso \
TF_VAR_account_id="$SVP_AWS_MGMT_ACCOUNT_ID" \
TF_VAR_log_archive_account_id="$SVP_AWS_LOG_ACCOUNT_ID" \
TF_VAR_security_account_id="$SVP_AWS_SECURITY_ACCOUNT_ID" \
TF_VAR_backup_account_id="$SVP_AWS_BACKUP_ACCOUNT_ID" \
TF_VAR_stg_account_id="$SVP_AWS_STG_ACCOUNT_ID" \
TF_VAR_prd_account_id="$SVP_AWS_PRD_ACCOUNT_ID" \
  terraform plan -destroy -input=false -out=baseline-hibernate.tfplan \
  -target=module.security.aws_config_configuration_recorder_status.this \
  -target=module.security.aws_config_delivery_channel.this \
  -target=module.security.aws_config_configuration_recorder.this \
  -target=aws_kms_key.stg_ebs -target=aws_kms_key.prd_ebs
AWS_PROFILE=anhnv-sso terraform show -no-color baseline-hibernate.tfplan \
  > "$SVP_SESSION_DIR/baseline-hibernate-plan.txt"
```

- **Kiểm:** `baseline-hibernate-plan.txt` chỉ có `destroy`, `0 to add, 0 to change`; mọi `aws_config_*` nằm dưới `module.security`, mỗi
  region một bản; còn lại chỉ `aws_kms_key.stg_ebs`, `prd_ebs` và alias của chúng. Có gì khác (rule, role, S3 Block Public Access): không
  apply, dán plan. Đúng thì:

  ```sh
  AWS_PROFILE=anhnv-sso terraform apply -input=false baseline-hibernate.tfplan \
    && rm baseline-hibernate.tfplan
  cd ../..
  ```

- **Mong đợi:** `Apply complete!`; hai key EBS vào `PendingDeletion` 30 ngày, huỷ được trong thời gian đó.
- **Bẫy:** từ đây tới lúc dựng lại không apply `aws/baseline` (lượt apply nào cũng tạo lại recorder và key).

### Bước (4): `aws/security`

Làm trọn mục [`aws/security` của `lab-teardown.md`](lab-teardown.md#awssecurity): gỡ cấu hình tổ chức của GuardDuty, Security Hub CSPM,
Inspector, detector của management, aggregator Config, analyzer, bus, rule, topic cảnh báo và key của nó.

- **Khác:** dòng **Kiểm** cuối của mục đó không áp dụng. Bỏ delegated admin không tắt GuardDuty hay Security Hub CSPM ở account nào:
  account thành viên thành account độc lập, giữ nguyên cài đặt
  ([AWS: deregister GuardDuty delegated administrator][gd-deregister],
  [Security Hub CSPM: disable organization integration][sh-orgs]).
  Detector GuardDuty của account thành viên do AWS bật qua auto-enable, ngoài state, nên bước (5), (7) tắt chúng bằng tay. Security Hub
  CSPM của các account khác đã tắt theo cờ `security_hub` `off`; chỉ `svp-security` còn bật.

### Bước (5): tạm dừng GuardDuty của account thành viên

Theo [Suspending GuardDuty for member account][gd-suspend-member]:
account thành viên bị tạm dừng không tính phí GuardDuty và giữ trạng thái đó khi rời delegated admin ở bước (6). Console GuardDuty của
`svp-security` (switch role như [Mở terminal](#mở-terminal)), lần lượt ở `ap-southeast-1` rồi `us-east-1`:

1. **Accounts**, phần auto-enable: không tự bật cho account nào (API `UpdateOrganizationConfiguration`, `autoEnableOrganizationMembers`
   `NONE`). Còn `ALL` thì bước kế bị từ chối
   ([StopMonitoringMembers](https://docs.aws.amazon.com/cli/latest/reference/guardduty/stop-monitoring-members.html)).
2. **Accounts**, chọn mọi account thành viên, **Actions**, **Suspend GuardDuty**, xác nhận. Status thành **Disabled (suspended)**.

Kiểm bằng profile chỉ đọc của từng account thành viên:

```sh
for p in anhnv-stg-ro anhnv-prd-ro anhnv-log-ro anhnv-backup-ro; do
  for r in ap-southeast-1 us-east-1; do
    d=$(AWS_PROFILE="$p" aws --no-cli-pager guardduty list-detectors \
      --region "$r" --query 'DetectorIds[0]' --output text)
    printf '%s %s ' "$p" "$r"
    AWS_PROFILE="$p" aws --no-cli-pager guardduty get-detector \
      --detector-id "$d" --region "$r" --query Status --output text
  done
done
```

- **Mong đợi:** mỗi dòng `DISABLED`. Dòng lỗi vì `DetectorId` là `None`: account chưa từng bật GuardDuty ở region đó, bỏ qua.
- **Bẫy:** dòng `ENABLED` là account chưa chọn ở bước 2 hay region chưa làm: làm lại bước 2 ở region đó, không sang bước (6).

### Bước (6): `aws/org`, một phần

Bỏ ba delegated admin của `svp-security`: GuardDuty (mỗi region của `guardduty_regions` trong
[`delegated-admins.tf`](../../aws/org/delegated-admins.tf)), Security Hub CSPM và Inspector. Tổ chức, OU, policy, Identity Center, trail và
delegated admin của Config, Access Analyzer (không tốn tiền) giữ nguyên.

```sh
aws/scripts/check-account.sh mgmt
cd aws/org
AWS_PROFILE=anhnv-sso \
TF_VAR_account_id="$SVP_AWS_MGMT_ACCOUNT_ID" \
  terraform plan -destroy -input=false -out=org-hibernate.tfplan \
  -target=aws_guardduty_organization_admin_account.security \
  -target=aws_securityhub_organization_admin_account.security \
  -target=aws_inspector2_delegated_admin_account.security
AWS_PROFILE=anhnv-sso terraform show -no-color org-hibernate.tfplan \
  > "$SVP_SESSION_DIR/org-hibernate-plan.txt"
```

- **Kiểm:** `org-hibernate-plan.txt` chỉ có `destroy` của ba loại tài nguyên trên (GuardDuty mỗi region một bản); có account, OU, policy
  hay `aws_ssoadmin_*`: không apply, dán plan. Đúng thì:

  ```sh
  AWS_PROFILE=anhnv-sso terraform apply -input=false org-hibernate.tfplan \
    && rm org-hibernate.tfplan
  cd ../..
  ```

- **Bẫy:** từ đây tới lúc dựng lại không apply `aws/org` không `-target`: lượt đó đăng ký lại delegated admin, GuardDuty và Security Hub
  CSPM bật lại ở `svp-security`.

### Bước (7): tắt GuardDuty, Security Hub CSPM của `svp-security`

`svp-security` giờ là account độc lập, không còn thành viên. Console của nó (switch role), ở `ap-southeast-1` rồi `us-east-1`:

1. **GuardDuty**, **Settings**, phần **Suspend GuardDuty**: **Disable GuardDuty**, xác nhận
   ([Suspending or disabling GuardDuty](https://docs.aws.amazon.com/guardduty/latest/ug/guardduty_suspend-disable.html)). Disable xoá
   detector và finding; lúc dựng lại, đăng ký delegated admin tạo detector mới như lần đầu.
2. **Security Hub CSPM**, **Settings**, **General**, phần **Disable Security Hub CSPM**: tắt, xác nhận
   ([Disabling Security Hub CSPM](https://docs.aws.amazon.com/securityhub/latest/userguide/securityhub-disable.html)).

```sh
for r in ap-southeast-1 us-east-1; do
  printf '%s guardduty: ' "$r"
  AWS_PROFILE=anhnv-security-ro aws --no-cli-pager guardduty list-detectors \
    --region "$r" --query 'length(DetectorIds)' --output text
  AWS_PROFILE=anhnv-security-ro aws --no-cli-pager securityhub describe-hub \
    --region "$r" --query HubArn --output text
  AWS_PROFILE=anhnv-security-ro aws --no-cli-pager configservice \
    describe-configuration-recorders --region "$r" \
    --query 'length(ConfigurationRecorders)' --output text
done
AWS_PROFILE=anhnv-security-ro aws --no-cli-pager inspector2 batch-get-account-status \
  --region ap-southeast-1 --query 'accounts[].state.status' --output text
```

- **Mong đợi:** mỗi region `guardduty: 0`, `describe-hub` lỗi `InvalidAccessException` (account không còn bật Security Hub CSPM), số
  recorder Config `0`; Inspector `DISABLED`.
- **Bẫy:** **Disable GuardDuty** bị từ chối vì còn thành viên: **Accounts**, chọn từng account, gỡ liên kết rồi xoá
  ([Disassociating member account](https://docs.aws.amazon.com/guardduty/latest/ug/disassociate-remove-member-account-from-admin.html)),
  rồi làm lại bước 1.

### Bước (8): `aws/log-archive`, một phần

Gỡ key `alias/svp-log-archive` ở `us-east-1` (khoá `waf` của `key_regions` trong [`main.tf`](../../aws/log-archive/main.tf)) cùng hai
bucket nó mã hoá (`waf`, `cloudfront`: log WAF và CloudFront của các buổi đã qua) và delivery destination của CloudFront. Bucket trail
(Object Lock GOVERNANCE 365 ngày, [`buckets.tf`](../../aws/log-archive/buckets.tf)), key `home` mã hoá nó và các bucket khác ở home
region giữ nguyên: xoá key `home` thì log trail còn khoá không đọc được nữa.

1. **Sửa local, không commit**: ở `aws/log-archive/buckets.tf`, `aws_s3_bucket.log` đổi `prevent_destroy = true` thành `false` và thêm
   `force_destroy = each.value.key == "waf"` (chỉ hai bucket `us-east-1` được xoá khi còn object); ở `kms.tf`, `aws_kms_key.log` đổi
   `prevent_destroy = true` thành `false`.
2. **Ghi `force_destroy` của hai bucket vào state:**

   ```sh
   aws/scripts/check-account.sh mgmt
   cd aws/log-archive
   AWS_PROFILE=anhnv-sso \
   TF_VAR_account_id="$SVP_AWS_MGMT_ACCOUNT_ID" \
   TF_VAR_log_archive_account_id="$SVP_AWS_LOG_ACCOUNT_ID" \
   TF_VAR_security_account_id="$SVP_AWS_SECURITY_ACCOUNT_ID" \
   TF_VAR_stg_account_id="$SVP_AWS_STG_ACCOUNT_ID" \
   TF_VAR_prd_account_id="$SVP_AWS_PRD_ACCOUNT_ID" \
     terraform plan -input=false -out=log-archive.tfplan \
     -target='aws_s3_bucket.log["waf"]' -target='aws_s3_bucket.log["cloudfront"]'
   AWS_PROFILE=anhnv-sso terraform show -no-color log-archive.tfplan \
     > "$SVP_SESSION_DIR/log-archive-plan.txt"
   ```

   - **Mong đợi:** `0 to add, 2 to change, 0 to destroy`, chỉ `force_destroy` của `aws_s3_bucket.log["waf"]`, `["cloudfront"]`; khác
     thì không apply, dán plan. Đúng thì
     `AWS_PROFILE=anhnv-sso terraform apply -input=false log-archive.tfplan && rm log-archive.tfplan`.
3. **Gỡ:**

   ```sh
   AWS_PROFILE=anhnv-sso \
   TF_VAR_account_id="$SVP_AWS_MGMT_ACCOUNT_ID" \
   TF_VAR_log_archive_account_id="$SVP_AWS_LOG_ACCOUNT_ID" \
   TF_VAR_security_account_id="$SVP_AWS_SECURITY_ACCOUNT_ID" \
   TF_VAR_stg_account_id="$SVP_AWS_STG_ACCOUNT_ID" \
   TF_VAR_prd_account_id="$SVP_AWS_PRD_ACCOUNT_ID" \
     terraform plan -destroy -input=false -out=log-archive-destroy.tfplan \
     -target='aws_kms_key.log["waf"]' \
     -target='aws_s3_bucket.log["waf"]' -target='aws_s3_bucket.log["cloudfront"]'
   AWS_PROFILE=anhnv-sso terraform show -no-color log-archive-destroy.tfplan \
     > "$SVP_SESSION_DIR/log-archive-destroy-plan.txt"
   ```

   - **Kiểm:** `log-archive-destroy-plan.txt` chỉ có `destroy`, `0 to add, 0 to change`; mọi địa chỉ có khoá `["waf"]` hay
     `["cloudfront"]`, hay là `aws_cloudwatch_log_delivery_destination*`. Có `["cloudtrail"]`, `["home"]` hay bucket home region khác: không
     apply, dán plan. Đúng thì (bucket nhiều object xoá lâu):

     ```sh
     AWS_PROFILE=anhnv-sso terraform apply -input=false log-archive-destroy.tfplan \
       && rm log-archive-destroy.tfplan
     ```

   - **Mong đợi:** key `us-east-1` vào `PendingDeletion` 30 ngày, huỷ được trong thời gian đó.
4. **Hoàn tác sửa local** (`git checkout -- buckets.tf kms.tf`), `cd ../..`. Tới lúc dựng lại không apply root này.

### Bước (9): kiểm cuối

```sh
aws/scripts/sweep.sh stg; echo "exit $?"
aws/scripts/sweep.sh prd; echo "exit $?"
aws/scripts/sweep.sh mgmt; echo "exit $?"
```

- **Mong đợi:** ba lệnh `exit 0`. Ở stg, prd không dòng `kept` nào có `Stack=baseline` (root `aws/accounts/<env>` đã gỡ), chỉ còn `kept`
  của `Stack=security-baseline` (rule của `aws/baseline`) và key `pending deletion`. Ở mgmt không dòng nào có `Stack=security`. Dòng đếm
  được (không `kept`, không `pending deletion`): xoá theo lệnh `sweep.sh` in kèm, chạy lại.

Ba account của OU Security nằm ngoài `sweep.sh`; đọc bằng profile chỉ đọc:

```sh
for r in ap-southeast-1 us-east-1; do
  printf '%s log-archive key: ' "$r"
  AWS_PROFILE=anhnv-log-ro aws --no-cli-pager kms list-aliases --region "$r" \
    --query "Aliases[?AliasName=='alias/svp-log-archive'].TargetKeyId" --output text
done
AWS_PROFILE=anhnv-backup-ro aws --no-cli-pager backup list-backup-vaults --region ap-southeast-1 \
  --query "BackupVaultList[?starts_with(BackupVaultName, 'svp-')].BackupVaultName" --output text
```

- **Mong đợi:** một id key ở `ap-southeast-1`, không gì ở `us-east-1`; danh sách vault trống. `svp-security` đã kiểm ở bước (7).
- **Kiểm sau 7 ngày:** Cost Explorer theo account như [7f của `org-security-setup.md`](org-security-setup.md#7f-chi-phí-sau-1-và-7-ngày);
  mỗi ngày chỉ còn các dòng của [Giữ lại và phí](#giữ-lại-và-phí).

## Giữ lại và phí

Giá niêm yết, USD mỗi tháng, ước (chưa đo cho trạng thái này); số của các root lấy từ bảng phí giữ của
[chương 15](../handbook/15-cost.md#chi-phí), nơi giữ nguồn ADR của từng số.

| Giữ | Root | Vì sao giữ | Phí | Nguồn |
| --- | --- | --- | --- | --- |
| Tổ chức, OU, policy (SCP, RCP, tag, Backup), năm account thành viên | `aws/org` | Đóng account không đảo ngược; account giữ quota, xác minh CloudFront | 0 | Chương 15, ghi chú dưới bảng dịch vụ |
| IAM Identity Center, permission set, nhóm nền tảng | `aws/org` | Đường đăng nhập của mọi profile | 0 | Như trên |
| Trail `svp-audit` | `aws/org` | Audit của tổ chức cả lúc ngủ; bản đầu management event miễn phí | ~0 | Chương 15, bảng phí giữ, dòng `aws/org` |
| Bucket trail cũ `svp-cloudtrail-<mgmt>`, key `alias/svp-cloudtrail` | `aws/org` | Object Lock còn khoá log; xoá key thì log không đọc được | key 1; log 0,03 | Chương 15, dòng `aws/org`, dòng S3 |
| Bucket Log Archive ở home region, key `alias/svp-log-archive` (`home`) | `aws/log-archive` | Bucket trail khoá 365 ngày; key mã hoá nó | key 1; lưu trữ ≤ 1,1 | Chương 15, dòng `aws/log-archive` |
| Bucket state, key `alias/svp-tfstate`, budget, Cost Anomaly Detection | `aws/bootstrap` | State của mọi root management; báo tiền | key 1; bucket < 0,01; budget 0 | Chương 15, dòng `aws/bootstrap` |
| Rule EventBridge, S3 Block Public Access, mã hoá EBS mặc định | `aws/baseline` (phần còn) | Guardrail không tốn tiền | 0 | Chương 15, ghi chú dưới bảng dịch vụ (EventBridge) |
| Detector GuardDuty tạm dừng ở account thành viên | ngoài state | Gỡ cần quyền ghi trong từng account | 0 | [GuardDuty: suspending member account](https://docs.aws.amazon.com/guardduty/latest/ug/suspending-guardduty-member-account-from-admin.html) |
| KMS key, secret ở trạng thái chờ xoá | — | Huỷ được trong thời gian chờ | 0 | [KMS pricing](https://aws.amazon.com/kms/pricing/), [Secrets Manager: delete secret](https://docs.aws.amazon.com/secretsmanager/latest/userguide/manage_delete-secret.html) |
| **Cộng** | | | **~4,2** | Cộng cột |

- **Xoay key:** ba key giữ lại bật xoay tự động; theo [KMS pricing](https://aws.amazon.com/kms/pricing/), lần xoay thứ nhất và thứ hai
  mỗi lần thêm 1 USD mỗi key mỗi tháng, từ lần thứ ba không thêm.
- **Chưa gồm:** request KMS và PUT S3 của trail, phần lưu trữ log tăng theo tháng; đọc ở Cost Explorer sau 7 ngày.
- **Số đã bỏ:** phần còn lại của phí giữ (GuardDuty, Security Hub CSPM, Config, ECR, AMP, secret, zone, key của account env, bản copy
  backup): bảng phí giữ của [chương 15](../handbook/15-cost.md#chi-phí).

## CI khi ngủ đông

Bước (1) gỡ repo ECR và role OIDC của CI (`ci_roles` ở `locals` của `aws/accounts/<env>`, role plan của module `ci_plan_role`). Từ đó
các job dưới đây đỏ tới khi dựng lại. Không job nào là check bắt buộc của pull request, nên không PR nào bị kẹt:

| Repo, workflow | Job | Khi nào chạy | Vì sao đỏ |
| --- | --- | --- | --- |
| `svp-backend`, `svp-frontend`: `images.yml` | `ecr-copy` | Mỗi push vào `main` có image | Role `svp-ci-ecr-release-*` và repo ECR stg không còn |
| như trên | `promote` | Sau `ecr-copy` | Không bản ECR nào để đưa lên stg; phát hành stg dừng |
| như trên | `rescan` | Cron mỗi ngày | Role `svp-ci-ecr-rescan-*` không còn |
| như trên | `images-ok` (lượt trên `main`) | Sau các job trên | Đọc kết quả các job trên |
| `svp-infra`: `plan.yml` | `plan` | PR đổi Terraform của root env, sau khi người học duyệt environment `terraform-plan` | Role `svp-ci-terraform-plan` không còn; Reject lượt đó thay vì duyệt |

- Trên `pull_request`, `ecr-copy`, `promote`, `rescan` không chạy, nên `images-ok` của PR vẫn xanh. Ruleset của `svp-infra` chỉ đòi
  `infra-ok`, `pr-title` ([`github/rulesets.tf`](../../github/rulesets.tf)), nên `plan` đỏ không chặn merge.
- **Không** `gh workflow disable images.yml`: workflow đó cũng chạy trên `pull_request` và sinh check bắt buộc `images-ok`; tắt nó thì
  mọi PR của hai repo code kẹt. Muốn tắt riêng `rescan` hay `ecr-copy` khi ngủ đông phải sửa workflow.

## Dựng lại trước buổi prd

Theo thứ tự áp lần đầu của [mục lục runbook](README.md#thứ-tự-dựng-một-lần), bỏ phần còn giữ. Root management plan trên state cũ trong
bucket của `aws/bootstrap`, nên mỗi plan chỉ đòi tạo lại phần đã gỡ; root `aws/accounts/<env>` dựng như lần đầu (state local rồi chuyển
vào bucket mới), không import tay. GuardDuty, Security Hub CSPM không còn dùng thử 30 ngày: tính phí từ lúc bật lại.

- [ ] **Code trên `main`**, `aws/scripts/tfvars.sh init`, biến account, `SVP_SESSION_DIR` như [Mở terminal](#mở-terminal).
- [ ] **`aws/log-archive`**: [bước (3) của `org-security-setup.md`](org-security-setup.md#bước-3-awslog-archive). Mong plan chỉ tạo lại
  key `us-east-1`, hai bucket và delivery destination của bước (8).
- [ ] **`aws/org`** đủ: [bước (4)](org-security-setup.md#bước-4-awsorg-đủ). Mong plan chỉ tạo lại ba delegated admin của bước (6);
  đăng ký làm GuardDuty, Security Hub CSPM bật lại ở `svp-security`.
- [ ] **`aws/security`**: [bước (5)](org-security-setup.md#bước-5-awssecurity), gồm xác nhận email SNS của topic mới (5e).
  - **Kiểm GuardDuty thành viên:** console GuardDuty của `svp-security` (switch role), **Accounts**, ở cả hai region: mọi account
    `Enabled`. Account còn **Disabled (suspended)** từ bước (5): chọn nó, bật lại GuardDuty (API
    [StartMonitoringMembers](https://docs.aws.amazon.com/cli/latest/reference/guardduty/start-monitoring-members.html)); vòng lặp kiểm
    của [bước (5)](#bước-5-tạm-dừng-guardduty-của-account-thành-viên) phải in `ENABLED` mọi dòng.
- [ ] **`aws/baseline`**: [bước (6)](org-security-setup.md#bước-6-awsbaseline). Mong plan chỉ tạo lại recorder Config của `svp-security`
  (và key EBS khi khối còn trong code).
- [ ] **`aws/backup`**: [bước (5) của `backup-setup.md`](backup-setup.md#bước-5-awsbackup).
- [ ] **`aws/accounts/prd` rồi `stg`**: [`accounts-setup.md`](accounts-setup.md) từ bước (1), gồm việc tay:
  - **Uỷ quyền NS:** bốn `NS` `aws` mới ở Cloudflare ([5a](accounts-setup.md#5a-prd-dns-cha-uỷ-quyền-awsdomain)); mục
    `stg.aws.<domain>` trở lại `delegated_subdomains` của `prd.auto.tfvars` ([5b](accounts-setup.md#5b-stg-zone-prd-uỷ-quyền-stgawsdomain)).
  - **DNSSEC:** zone prd ký ngay ở apply đầu; `DS` mới ở Cloudflare theo [bước (3) của `edge-setup.md`](edge-setup.md#bước-3-chuỗi-tin-cậy)
    (KSK mới nên `DS` cũ không dùng lại được). Hạ TTL ([2a](edge-setup.md#bước-2a-hạ-ttl-của-zone-prd)) làm lại vì zone là zone mới.
  - **ACM:** cert của buổi do `aws/envs/<env>` xin và xác thực bằng bản ghi trong zone env, không việc tay; chỉ cần uỷ quyền đã lan
    truyền trước buổi (`verify.sh dnssec`).
  - Phần backup của root: [bước (6), (7) của `backup-setup.md`](backup-setup.md#bước-6-awsaccountsstg-awsaccountsprd).
- [ ] **Nền tảng**: [`platform-setup.md`](platform-setup.md#thứ-tự-áp-lần-đầu) bước (5)–(8) cho hai account: vỏ secret cache trước, PAT
  GHCR và token Docker Hub ghi lại (secret cũ đã xoá), secret GitHub còn nguyên nên bước (7) chỉ kiểm, quota (8) còn theo account nên chỉ
  kiểm; bước (10) sau buổi đầu có span.
- [ ] **GitHub**: `make github-check` ([`github-setup.md`](github-setup.md)), environment `terraform-plan` và secret còn nguyên.
- [ ] **Image vào ECR**: repo phát hành tạo lại thì rỗng. Chạy `images.yml -f services=all` của hai repo code, chờ PR promote stg merge
  trước buổi ([bước 5 của `kms-consolidation.md`](kms-consolidation.md#bước-5-chép-lại-bản-phát-hành-vào-ecr)).
- [ ] **Một buổi stg** trọn theo [`session-stg.md`](session-stg.md), rồi mới [buổi prd](session-prd.md).

## Khi một bước đỏ

- Lỗi Terraform (khoá state, plan cũ, apply dừng giữa chừng, plan đòi gỡ thứ ngoài mục): như
  [Khi một bước đỏ của `lab-teardown.md`](lab-teardown.md#khi-một-bước-đỏ).
- Plan `-target` in cảnh báo `Resource targeting is in effect`: đúng ý; đọc kỹ danh sách tài nguyên trong file `.txt`.
- **Switch role** bị từ chối: phiên console không phải permission set quản trị của management; đăng nhập lại qua access portal đúng
  permission set đó.
- Lỡ apply `aws/org` hay `aws/baseline` đủ khi đang ngủ: GuardDuty, Security Hub CSPM, recorder Config bật lại; làm lại bước (3), (5)–(7).

[gd-deregister]:
  https://aws.amazon.com/blogs/mt/aws-organizations-moving-an-organization-member-account-to-another-organization-part-2/
[sh-orgs]: https://docs.aws.amazon.com/securityhub/latest/userguide/disable-orgs-integration.html
[gd-suspend-member]:
  https://docs.aws.amazon.com/guardduty/latest/ug/suspending-guardduty-member-account-from-admin.html
