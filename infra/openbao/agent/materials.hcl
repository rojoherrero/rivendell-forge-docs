log_level       = "warn"
exit_after_auth = true

vault {
  address = "http://openbao:8200"
}

auto_auth {
  method "approle" {
    mount_path = "auth/approle"
    config = {
      role_id_file_path                   = "/tmp/openbao-agent/materials/role_id"
      secret_id_file_path                 = "/tmp/openbao-agent/materials/secret_id"
      remove_secret_id_file_after_reading = true
    }
  }
}

template_config {
  exit_on_retry_failure = true
}

template {
  contents    = "{{ with secret \"secret/data/forge/materials\" }}{{ .Data.data.db_password }}{{ end }}"
  destination = "/secrets/materials/db_password"
  perms       = "0400"
}
