log_level       = "warn"
exit_after_auth = true

vault {
  address = "http://openbao:8200"
}

auto_auth {
  method "approle" {
    mount_path = "auth/approle"
    config = {
      role_id_file_path                   = "/tmp/openbao-agent/postgres/role_id"
      secret_id_file_path                 = "/tmp/openbao-agent/postgres/secret_id"
      remove_secret_id_file_after_reading = true
    }
  }
}

template_config {
  exit_on_retry_failure = true
}

template {
  contents    = "{{ with secret \"secret/data/forge/postgres\" }}{{ .Data.data.postgres_password }}{{ end }}"
  destination = "/secrets/postgres/postgres_password"
  perms       = "0400"
}

template {
  contents    = "{{ with secret \"secret/data/forge/postgres\" }}{{ .Data.data.identity_db_password }}{{ end }}"
  destination = "/secrets/postgres/identity_db_password"
  perms       = "0400"
}

template {
  contents    = "{{ with secret \"secret/data/forge/postgres\" }}{{ .Data.data.smiths_db_password }}{{ end }}"
  destination = "/secrets/postgres/smiths_db_password"
  perms       = "0400"
}

template {
  contents    = "{{ with secret \"secret/data/forge/postgres\" }}{{ .Data.data.materials_db_password }}{{ end }}"
  destination = "/secrets/postgres/materials_db_password"
  perms       = "0400"
}

template {
  contents    = "{{ with secret \"secret/data/forge/postgres\" }}{{ .Data.data.commissions_db_password }}{{ end }}"
  destination = "/secrets/postgres/commissions_db_password"
  perms       = "0400"
}
