variable "environment" {
  description = "Name der Umgebung (staging, prod). Fliesst in Namen, Tags und config.js ein."
  type        = string

  validation {
    condition     = contains(["staging", "prod"], var.environment)
    error_message = "environment muss staging oder prod sein."
  }
}

variable "aws_profile" {
  description = "AWS-CLI-Profil, nur für das Leeren der Buckets bei tofu destroy (local-exec)"
  type        = string
}

variable "region" {
  description = "AWS-Region, nur für das Leeren der Buckets bei tofu destroy (local-exec)"
  type        = string
}

variable "instance_type" {
  description = "EC2-Instanztyp"
  type        = string
  default     = "t2.micro"
}

# Die Laufzeitumgebung ist für alle Umgebungen gleich (Produktionsnähe). Die Root-Module überschreiben diese
# Werte nicht.
variable "ami_name" {
  description = "Exakter Name des Amazon-Linux-2023-Images. Fixiert zusammen mit dem Paket-Repository die installierten Versionen."
  type        = string
  default     = "al2023-ami-2023.12.20261117.0-kernel-6.18-x86_64"
}

variable "corretto_version" {
  description = "Version des Pakets java-25-amazon-corretto-headless (epoch:version-release)"
  type        = string
  default     = "1:25.0.5.1.2-1.amzn2023.1"
}

variable "nginx_version" {
  description = "Version des Pakets nginx (epoch:version-release)"
  type        = string
  default     = "1:1.30.6-1.amzn2023.0.1"
}

variable "ttyd_version" {
  description = "ttyd-Release auf GitHub"
  type        = string
  default     = "1.7.7"
}

variable "ttyd_sha256" {
  description = "SHA-256 von ttyd.x86_64 aus dem ttyd-Release (SHA256SUMS)"
  type        = string
  default     = "8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55"
}

variable "ssh_allowed_cidr" {
  description = "IP-Bereich für SSH auf Port 22, z. B. die eigene IP als x.x.x.x/32. null: kein SSH, kein Key Pair."
  type        = string
  default     = null
}

variable "public_key_path" {
  description = "Pfad zum öffentlichen SSH-Schlüssel (nur mit ssh_allowed_cidr)"
  type        = string
  default     = "~/.ssh/tictactest_ec2.pub"
}

variable "key_pair_name" {
  description = "Name des Key Pairs. Standard: tictactest-<umgebung>. Ein anderer Name ersetzt die Instanz."
  type        = string
  default     = null
}

variable "termination_protection" {
  description = "EC2-Löschschutz (disable_api_termination). tofu destroy schlägt fehl, solange er an ist."
  type        = bool
  default     = false
}
