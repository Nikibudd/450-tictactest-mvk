# Gemeinsam für alle Umgebungen, per Symlink eingebunden. Werte pro Umgebung in terraform.tfvars (nicht im Repo).
variable "aws_profile" {
  description = "AWS-CLI-Profil mit den Learner-Lab-Credentials (~/.aws/credentials)"
  type        = string
  default     = "learnerlab"
}

variable "region" {
  description = "AWS-Region; das Learner Lab erlaubt nur us-east-1 und us-west-2"
  type        = string
  default     = "us-east-1"
}

variable "ssh_allowed_cidr" {
  description = "IP-Bereich für SSH, z. B. die eigene IP als x.x.x.x/32. Leer lassen: kein SSH."
  type        = string
  default     = null
}
