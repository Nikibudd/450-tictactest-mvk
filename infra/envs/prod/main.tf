# prod: hier spielen die Spielerinnen und Spieler. Bekommt nur Releases, die auf staging abgenommen sind.
locals {
  environment = "prod"
}

module "tictactest" {
  source = "../../modules/tictactest"

  environment   = local.environment
  aws_profile   = var.aws_profile
  region        = var.region
  instance_type = "t2.micro"

  # kein SSH-Zugang von aussen: kein Key Pair, Port 22 zu. Im Notfall SSM.
  ssh_allowed_cidr = null
  # Löschschutz: tofu destroy schlägt fehl, bis er bewusst abgeschaltet wird (siehe docs/environments.md)
  termination_protection = true
}
