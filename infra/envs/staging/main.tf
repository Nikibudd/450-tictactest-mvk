# staging: die bisherige Umgebung. Releases landen hier automatisch und werden abgenommen.
locals {
  environment = "staging"
}

module "tictactest" {
  source = "../../modules/tictactest"

  environment   = local.environment
  aws_profile   = var.aws_profile
  region        = var.region
  instance_type = "t2.micro" # gleich wie prod, sonst sagt ein Lasttest nichts über prod

  # SSH für die Fehlersuche, nur von der eigenen IP (terraform.tfvars)
  ssh_allowed_cidr = var.ssh_allowed_cidr
}
