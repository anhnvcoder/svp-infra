# svp-infra — Terraform của lab short-video-platform: hướng dẫn cho agent

File này theo định dạng [AGENTS.md](https://agents.md): luật làm việc cho mọi agent.

Đọc trước khi làm bất cứ việc gì: [`README.md`](README.md) (bản đồ root, lệnh kiểm, luật an toàn; tra cứu đủ ở
[`docs/reference/checks.md`](docs/reference/checks.md), [`docs/reference/operations.md`](docs/reference/operations.md)) và
[ADR-0034](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0034-aws-stage7.md) (thiết kế hạ tầng AWS). Thiết kế và
quyết định chung của lab nằm ở `docs/` của repo code (bản clone `<workspace>/backend`); đổi một quyết định đã chốt thì đề xuất kèm ADR ở đó.

## An toàn cloud

- **AI chỉ chạy:** `make check` (các nhóm `check-terraform`, `check-lint`, `check-test`, `check-scripts` và từng target của chúng:
  `fmt-check`, `validate`, `tflint`, `tfdocs-check`, `trivy`, `shellcheck`, `zizmor`, `docs-check`, `diagrams-check`,
  `session-test`, `test-guard`, `test`, `ci-plan-test`, `infracost-test`, `inventory-check`, `inventory-test`, `runbook-lines-test`),
  `make fmt`, `make tfdocs`
  (terraform-docs, chỉ đọc `.tf`), `make diagrams` (D2, chỉ đọc `.d2`), `make inventory` (plan của `terraform test` trên provider giả
  của mọi root, trong bản chép đã bỏ file cá nhân, container `--network none`, không credential; ghi `docs/reference/inventory.md` và
  `docs/diagrams/inventory/`), `make shellcheck SH='<file …>'` (một script đang sửa),
  `make pre-commit FILES='<file …>'` (phép kiểm của hook, không mạng), `make lock`, tức
  `terraform fmt`, `terraform init -backend=false`, `terraform validate`, `terraform providers lock`; `bash -n`,
  test script với lệnh giả trên PATH; `aws --version`.
- **`terraform test` chỉ qua `make test`** (và `make inventory`, cuối mục này), target tự ép ba điều kiện, không tin người viết
  test: (1) chạy trong container image Terraform ghim digest (`TERRAFORM_IMAGE`) với `--network none`; (2) không truyền credential nào:
  `env -u` mọi biến `AWS_*`, không `-e AWS_*`, không mount `~/.aws`, `.envrc`, `backend.hcl` (chỉ mount thư mục module
  và cache provider, cả hai chỉ đọc; module chứa `.envrc` hay `backend.hcl` bị từ chối); (3) mỗi `tests/*.tftest.hcl` có
  `mock_provider "aws"` và mọi `run` là `command = plan`, kiểm theo khuôn cố định (allowlist) chứ không dò từng cách
  viết sai: đúng một dòng `mock_provider "aws" {` (hay `mock_provider "aws" {}`) đứng riêng; mỗi `run` mở bằng dòng
  `run "<tên>" {` (chữ, số, `_`, `-`) và dòng không trống đầu tiên bên trong là `command = plan`; dòng khác bắt đầu bằng
  `run`, `mock_provider`, `provider`, `override_`, `module`, `command` hay `/*`, dòng nào chứa `alias`, `*/` hay `<<`
  (heredoc), symlink trong thư mục module và `*.tftest.json` đều bị từ chối, target nêu file và dòng. `make test-guard`
  kiểm chính ba điều kiện với `docker` giả. `make inventory`, `inventory-check` cũng chạy `terraform test`, theo hai điều kiện đầu, trên
  bản chép của repo đã bỏ `*.auto.tfvars`, `backend*.hcl`, `.envrc`, state, override (file test của chúng ở `ci/inventory/`, có mock cho
  provider alias và provider khác `aws`); `make inventory-test` kiểm các luật đó với `docker` giả. AI không chạy `terraform test` trần.
- **AI không chạy lệnh nào chạm account AWS, kể cả chỉ đọc:** `terraform init` có backend, `plan`, `apply`, `destroy`, `import`,
  `state`, `output`, `test` trần (ngoài `make test`, `make inventory`, `inventory-check`), `refresh`; `aws` (trừ `--version`);
  script hay chương trình dùng SDK AWS; script buổi và script dựng của `aws/scripts/` (`sso-profiles.sh`, `accounts.sh`, `tfvars.sh`,
  `verify.sh`, `preflight.sh`…: việc của người học như script buổi, kể cả lệnh chỉ đọc, vì chúng đều gọi `aws`; AI chỉ chạy test
  của chúng với lệnh giả);
  `make ci-plan` (target của job CI, từ chối chạy ngoài GitHub Actions). `make infracost`,
  `make infracost-comment` không chạm AWS nhưng cần khoá API Infracost của người học: AI không chạy chúng với khoá. Target
  ghi cài đặt GitHub (`github-settings`, `github-secrets`, `infracost-key`, `github-tfvars`, `github-plan`, `github-apply`,
  `github-app`, `github-app-key`) là của người học; AI chỉ chạy `make github-app-test` và `make github-check` (chỉ đọc).
- **Mọi lệnh chạm account do người học chạy** theo script và runbook viết sẵn, mỗi bước một khối, nói rõ cần dán lại output nào và tìm gì
  trong đó. Mỗi account một biến account (export trong terminal, không ghi vào file nào) và profile SSO (bảng đủ ở mục "Account và
  profile" của [`docs/reference/operations.md`](docs/reference/operations.md#account-và-profile)):

  | Account | Profile ghi | Profile chỉ đọc | Biến account | Root |
  | --- | --- | --- | --- | --- |
  | management | `anhnv-sso` | — | `SVP_AWS_MGMT_ACCOUNT_ID` | `aws/bootstrap`, `aws/org`, `github/`; `aws/log-archive`, `aws/security`, `aws/baseline`, `aws/backup` qua role |
  | `svp-log-archive` | — | `anhnv-log-ro` | `SVP_AWS_LOG_ACCOUNT_ID` | — |
  | `svp-security` | — | `anhnv-security-ro` | `SVP_AWS_SECURITY_ACCOUNT_ID` | — |
  | `svp-backup` | — | `anhnv-backup-ro` | `SVP_AWS_BACKUP_ACCOUNT_ID` | — |
  | `svp-stg`, `svp-prd` | `anhnv-<env>` | `anhnv-<env>-ro` | `SVP_AWS_STG_ACCOUNT_ID`, `SVP_AWS_PRD_ACCOUNT_ID` | `aws/accounts/<env>` (sống giữa các buổi: baseline, registry ECR và role CI, observability AMP, CloudWatch Logs, X-Ray; AMG theo cờ `managed_grafana` của `aws/paid-features.json`: với file của repo stg và prd không có), `aws/envs/<env>`, `aws/gitops/<env>` |

  Lệnh viết sẵn ghi profile của đúng account đó ngay trong lệnh, `aws --no-cli-pager <dịch vụ> …` (không có thì `less` chặn vòng lặp),
  `TF_VAR_account_id` từ biến của account đó, và `--region` (`ap-southeast-1` cho dịch vụ theo region và STS, `us-east-1` cho
  Organizations, IAM, Cost Explorer, WAF, cert ACM và log chuẩn của CloudFront (delivery destination ở `aws/log-archive`, delivery
  source và delivery ở account env), KMS key, alarm và query log của DNSSEC Route 53, Pricing Plan Manager và API Free Tier, region của
  Identity Center cho `sso-admin`, `identitystore`); không dựa vào region của profile, không một `AWS_PROFILE` chung cho cả repo. Root
  qua role (`aws/log-archive`, `aws/security`, `aws/baseline`, `aws/backup`) chạy bằng `anhnv-sso` với `TF_VAR_account_id` của
  management; provider của account đích assume `OrganizationAccountAccessRole`, id đích từ
  `TF_VAR_<log_archive|security|backup|stg|prd>_account_id` đặt trong lệnh từ biến tương ứng. Root `aws/envs/<env>` cần thêm
  `SVP_AWS_LOG_ACCOUNT_ID` và `SVP_AWS_BACKUP_ACCOUNT_ID` (`tf.sh` đặt `TF_VAR_log_archive_account_id`, `TF_VAR_backup_account_id`);
  root `aws/accounts/<env>` cần `TF_VAR_backup_account_id` trong lệnh; trong buổi nó chỉ apply qua
  `aws/scripts/tf.sh <env> account plan --open` (hay `--close`) rồi `tf.sh <env> account apply`: biến `session_open` mặc định `false`,
  nên `terraform plan`, `apply` trần trong buổi xoá workspace AMG của env có cờ `session`. Account của OU `Security` (`svp-log-archive`,
  `svp-security`, `svp-backup`) không có profile ghi hay bucket state riêng, root của chúng chạy từ management qua role; không thêm.
  Trước mọi lệnh ghi: `aws sts get-caller-identity` với **cùng profile** (`aws/scripts/check-account.sh mgmt|stg|prd`), hai bên cùng đọc
  account. Script buổi lấy profile và biến từ bảng env của `aws/scripts/lib.sh`. Buổi tạo tài nguyên kết thúc bằng lệnh destroy và lệnh
  quét sót (`sweep.sh <env>` rồi `sweep.sh mgmt`); AI nhắc tới khi người học xác nhận đã chạy cả hai.
- CI (`check.yml`) không có credential AWS, secret, OIDC hay environment nào. Ngoại lệ trong repo này là plan trên PR
  ([ADR-0076](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0076-terraform-plan-infracost-pr.md)): chỉ job `plan` của
  `.github/workflows/plan.yml` nhận role chỉ đọc `svp-ci-terraform-plan` của account env qua OIDC, trong environment `terraform-plan` mà
  người học duyệt từng lượt sau khi đọc diff của PR; không `apply`, không ghi hay khoá state, chỉ đăng tóm tắt
  đã che (`ci/terraform-plan.sh`). `.github/workflows/cost.yml` có một secret repo, `INFRACOST_API_KEY` (khoá API giá của Infracost,
  không credential AWS), chỉ vào container theo tên biến, không bao giờ trong tham số hay log (`ci/infracost.sh`). Ngoại lệ ngoài repo này
  ([ADR-0062](https://github.com/anhnvcoder/svp-backend/blob/main/docs/adr/0062-ecr-registry-ci-oidc.md) §5): workflow của hai
  repo code `svp-backend`, `svp-frontend` nhận role OIDC chỉ có quyền đẩy ECR (role rescan thêm quyền xoá để gỡ `vuln` cũ) trên các repo
  ECR mà bảng role của ADR đó giao cho repo nguồn và mục đích của nó (`ci_roles` ở `locals` của `aws/accounts/<env>`, module `registry`);
  role, trust và quyền là code ở đây, người học apply. Thêm ngoại lệ khác thì phải có ADR trước.
- **API EKS chỉ qua tunnel:** endpoint công khai của API tắt ở cả hai env; lệnh viết sẵn tới cluster (`kubectl`, script buổi, root
  `aws/gitops/<env>`) đi qua tunnel SSM tới bastion (output `api_tunnel_command` của `aws/envs/<env>`, người học giữ mở bằng
  `aws/scripts/tunnel.sh <env>`), mỗi env một cổng local (cột `tunnel` của `env_table`: stg `6444`, prd `6443`). Không bật lại endpoint
  công khai, không cho hai env chung một cổng; AI không mở tunnel.

## Quy ước

Quy ước chung (ngôn ngữ, tài liệu timeless, ADR, comment, Git, repo public, phụ thuộc): [`CONTRIBUTING.md` của
`anhnvcoder/.github`](https://github.com/anhnvcoder/.github/blob/main/CONTRIBUTING.md); dưới đây chỉ luật riêng của repo
này.

- **Ngôn ngữ viết:** file `.md` viết tiếng Việt.
- **Repo public, không commit:** state (`*.tfstate*`), plan (`*.tfplan`), `backend.hcl`, `backend-<env>.hcl`,
  `*.auto.tfvars` hay `terraform.tfvars` (chứa account ID, IP, email, tên miền thật), override (`*_override.tf`),
  `.terraform/`, `.session/`. Ví dụ và test dùng `000000000000`, `svp.example`, `<domain>`. Tên bucket theo
  `<tên>-<account>-<region>`, tính từ `var.account_id` lúc chạy, nên account thật vẫn không nằm trong file commit nào.
- **Alarm dịch vụ managed:** CloudWatch alarm nằm trong module của dịch vụ (biến `alarm_topic_arn`), tên
  `svp-<env>-<alarm>`, tag `Severity`; alarm `page` có runbook cùng tên ở `docs/runbooks/` của repo code. Mọi alarm gửi
  topic của module `alarms`; email nhận alarm chỉ qua `alarm_email` của `<env>.auto.tfvars` (không commit).
- **Root và module:** thư mục dưới `modules/` là module (không commit lock file), thư mục `*.tf` khác là root (commit
  `.terraform.lock.hcl` ba nền tảng bằng `make lock DIRS=<root>`). Provider ghim trong lock của root; module registry ghim version chính
  xác. Root đặt `default_tags` `Project=svp`, `ManagedBy=terraform`, `Stack=<tên>` và `allowed_account_ids = [var.account_id]`.
- **Root `github/`** (cài đặt GitHub của các repo trong `local.repositories` của `github/repositories.tf`, provider
  `integrations/github`): không provider AWS nên không `default_tags`, `allowed_account_ids`; `plan`, `apply` cần token GitHub admin và
  đăng nhập AWS (state ở bucket của `aws/bootstrap`), chỉ người học chạy.
- **Ngoại lệ trivy** (luật đủ ở đầu `.trivyignore.yaml`): sửa được thì sửa. Finding trong `.tf` của repo bỏ qua bằng
  `#trivy:ignore:<id>` ngay trên resource, lý do ở comment; finding trong module registry vào `.trivyignore.yaml`
  (`paths` không bao giờ là mọi file). Mỗi ngoại lệ ghi phạm vi trong lý do, một dòng mỗi id:
  `Scope: every environment.` hay `Scope: stg only; prd: <prd làm gì thay>.`. `make trivy` quét mỗi root với giá trị của
  env (`<root>/<env>.tfvars`), và ngoại lệ chỉ-stg không bao giờ che finding của prd: nó nằm ở lời gọi module trong root
  stg, hay trong module với điều kiện trên thuộc tính khác nhau giữa hai env, đặt đúng giá trị của stg
  (`#trivy:ignore:AWS-0039[create_kms_key=false]` của `aws/modules/eks/cluster.tf`). trivy khớp điều kiện trên thuộc
  tính chuỗi ở mọi nơi quét, còn trên bool hay số chỉ khi quét chính module, nên root của env cần ngoại lệ như vậy lặp
  lại nó, không điều kiện, ở lời gọi module của chính root đó. `.trivyignore.yaml` không có mục chỉ-stg nào (`paths`
  không phân biệt được env).
- **Docker** chỉ qua `Makefile` (`env -u DOCKER_DEFAULT_PLATFORM docker run …`, image ghim digest có dòng `# renovate:` ngay trên).
- **Card chạy song song** kiểm bằng `make check DIRS=<thư mục của mình>`: mỗi lượt chỉ ghi dưới thư mục đó, trừ cache provider và
  ruleset tflint `.plugin-cache/` dùng chung, ghi lần lượt qua khoá `.plugin-cache/lock` (mục "Chạy song song" của
  [`docs/reference/checks.md`](docs/reference/checks.md#chạy-song-song)).
- **CI và hook:** `check.yml` chạy mỗi nhóm `check-*` của `Makefile` thành một job song song; target mới vào đúng
  một nhóm, trừ `docs-check`, `diagrams-check` chạy ở job `docs` riêng. Phút billable là tổng phút các job (mỗi job làm
  tròn lên phút), không ít hơn một job tuần tự dù xong sớm hơn; repo public nên runner chuẩn miễn phí.
  `make hooks` bật hook `pre-commit` một lần mỗi clone (fmt, markdownlint, shellcheck, gitleaks trên file đã stage); phép chậm để CI.
- **Git:** mọi thay đổi vào `main` qua PR có `infra-ok` xanh (từ khi bật ruleset), squash merge.
- **Tiêu đề PR** thành tiêu đề commit squash, theo Conventional Commits: `<type>[(<scope>)][!]: <mô tả>`, `type` là một trong
  `feat fix chore docs refactor test ci build perf revert`, hoặc `Revert "<tiêu đề>"`; check `pr-title` (`.github/workflows/pr-title.yml`)
  chặn tiêu đề sai. Đổi regex thì đổi cùng bộ thử ở cả bốn repo có CI.
- **Đường có chủ** (`CODEOWNERS`): `CODEOWNERS`, `.github/`, `renovate.json`, `infracost.yml`, `infracost-usage.yml`, `Makefile`,
  `.trivyignore.yaml`, `github/`, `aws/`, `ci/`; PR đổi
  chúng cần Code Owner duyệt.
- **Workflow:** mọi workflow qua `make zizmor` sạch; ngoại lệ có chủ đích vào `.github/zizmor.yml`, mỗi mục một comment lý do.
- **Sơ đồ:** PR đổi kiến trúc mà một sơ đồ `docs/diagrams/*.d2` tả (account, luồng, dịch vụ) thì sửa `.d2` đó và chạy `make diagrams`
  trong cùng PR; không sửa SVG bằng tay (`make diagrams-check` đỏ khi SVG lệch nguồn). CI chỉ kiểm SVG khớp `.d2`; `.d2` khớp
  Terraform do người viết và review kiểm. Cách viết: [`docs/diagrams/README.md`](docs/diagrams/README.md).
