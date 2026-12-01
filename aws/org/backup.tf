# Only the management account can turn cross-account backup on, and the setting holds for every member account: the
# env accounts copy their recovery points into the vaults of svp-backup. The provider reads back every flag AWS returns,
# so the map lists all of them; multi-party approval and delegated administrator stay off.
# Design notes: docs/handbook/03-org.md.
resource "aws_backup_global_settings" "this" {
  global_settings = {
    isCrossAccountBackupEnabled     = "true"
    isDelegatedAdministratorEnabled = "false"
    isMpaEnabled                    = "false"
  }

  depends_on = [aws_organizations_organization.this]
}

# The backup policies run their plans with the opt-in of the management account, not of the member account. The
# resource writes the whole map: every type in aws/backup-resource-types.json, shared with the other roots, each on
# as AWS sets it. RDS and S3 are the two the policies select.
resource "aws_backup_region_settings" "this" {
  resource_type_opt_in_preference = { for t in jsondecode(file("${path.module}/../backup-resource-types.json")) : t => true }
}
