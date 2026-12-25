log_level       = "warn"
exit_after_auth = true

vault {
  address = "http://openbao:8200"
}

auto_auth {
  method "approle" {
    mount_path = "auth/approle"
    config = {
      role_id_file_path                   = "/tmp/openbao-agent/gateway/role_id"
      secret_id_file_path                 = "/tmp/openbao-agent/gateway/secret_id"
      remove_secret_id_file_after_reading = true
    }
  }
}

template_config {
  exit_on_retry_failure = true
}

template {
  contents    = "{{ with secret \"secret/data/forge/gateway\" }}{{ .Data.data.session_key }}{{ end }}"
  destination = "/secrets/gateway/session_key"
  perms       = "0400"
}
