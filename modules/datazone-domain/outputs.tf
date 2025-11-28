output "domain_id" {
  description = "ID do domínio root criado pelo módulo."
  value       = awscc_datazone_domain.domain.domain_id
}