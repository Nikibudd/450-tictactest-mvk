# Übernahme der bisherigen Umgebung (Root-Modul infra/) als staging: Die Ressourcen liegen jetzt im Modul.
# Ohne diese Blöcke würde OpenTofu alles unter den neuen Adressen neu erstellen und die alten löschen.
moved {
  from = aws_instance.tictactest
  to   = module.tictactest.aws_instance.tictactest
}

moved {
  from = aws_eip.tictactest
  to   = module.tictactest.aws_eip.tictactest
}

moved {
  from = aws_security_group.tictactest
  to   = module.tictactest.aws_security_group.tictactest
}

# das Key Pair hat jetzt count (prod hat keins)
moved {
  from = aws_key_pair.tictactest
  to   = module.tictactest.aws_key_pair.tictactest[0]
}

moved {
  from = awscc_s3_bucket.frontend
  to   = module.tictactest.awscc_s3_bucket.frontend
}

moved {
  from = awscc_s3_bucket.artifacts
  to   = module.tictactest.awscc_s3_bucket.artifacts
}

moved {
  from = aws_s3_bucket_policy.frontend_public_read
  to   = module.tictactest.aws_s3_bucket_policy.frontend_public_read
}

moved {
  from = aws_s3_object.frontend_config
  to   = module.tictactest.aws_s3_object.frontend_config
}

moved {
  from = terraform_data.empty_buckets_on_destroy
  to   = module.tictactest.terraform_data.empty_buckets_on_destroy
}
