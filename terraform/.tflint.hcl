# .tflint.hcl: tflint-Plugin fuer provider-spezifische Regeln (braucht `terraform init` davor, das der lint-Job in terraform.yml macht)
plugin "terraform" {
  enabled = true
}
