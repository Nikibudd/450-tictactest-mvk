# Gemeinsam für alle Umgebungen, per Symlink eingebunden. Die Deploy-Skripte und
# scripts/github-set-infra-vars.sh lesen diese Outputs.
output "environment" {
  value = module.tictactest.environment
}

output "frontend_url" {
  description = "Hier wird gespielt"
  value       = module.tictactest.frontend_url
}

output "backend_url" {
  description = "Web-Konsole (nginx + ttyd)"
  value       = module.tictactest.backend_url
}

output "version_url" {
  description = "Laufende Backend-Version"
  value       = module.tictactest.version_url
}

output "public_ip" {
  value = module.tictactest.public_ip
}

output "region" {
  value = module.tictactest.region
}

output "instance_id" {
  value = module.tictactest.instance_id
}

output "frontend_bucket" {
  value = module.tictactest.frontend_bucket
}

output "artifact_bucket" {
  value = module.tictactest.artifact_bucket
}

output "ssh_command" {
  value = module.tictactest.ssh_command
}
