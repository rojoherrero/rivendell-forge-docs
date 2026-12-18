log_level       = "warn"
exit_after_auth = true

vault {
  address = "http://openbao:8200"
}

auto_auth {
  method "approle" {
    mount_path = "auth/approle"
    config = {
      role_id_file_path                   = "/tmp/openbao-agent/identity/role_id"
      secret_id_file_path                 = "/tmp/openbao-agent/identity/secret_id"
      remove_secret_id_file_after_reading = true
    }
  }
}

template_config {
  exit_on_retry_failure = true
}

template {
  contents    = "{{ with secret \"secret/data/forge/identity\" }}{{ .Data.data.db_password }}{{ end }}"
  destination = "/secrets/identity/db_password"
  perms       = "0400"
}

template {
  contents    = "{{ with secret \"secret/data/forge/identity\" }}{{ .Data.data.jwt_signing_private_key }}{{ end }}"
  destination = "/secrets/identity/jwt_signing_private_key"
  perms       = "0400"
}

template {
  contents    = "{{ with secret \"secret/data/forge/identity\" }}{{ .Data.data.bootstrap_steward_password }}{{ end }}"
  destination = "/secrets/identity/bootstrap_steward_password"
  perms       = "0400"
}
