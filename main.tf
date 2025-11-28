data "aws_caller_identity" "current" {}
module "domains" {
  source   = "./modules/datazone-domain"
  for_each = { for d in var.domain_names : d => d }

  domain_name        = each.value
  sso_users          = var.sso_users
  sagemaker_subnets  = var.sagemaker_subnets
  sagemaker_vpc_id   = var.sagemaker_vpc_id
  root_domain_owners = var.root_domain_owners
  domain_units       = var.domain_units
  parent_units       = var.parent_units
  dominios_por_grupo = var.dominios_por_grupo



  providers = {
    aws             = aws
    aws.alternate   = aws.alternate
    awscc           = awscc
    awscc.alternate = awscc.alternate
  }

}


locals {
  root_domain_id = module.domains["datax-dataplatform-prd"].domain_id
}
data "aws_iam_role" "roleAmazonSageMaker" {
  name = "AmazonSageMakerProvisioning-${data.aws_caller_identity.current.account_id}-${local.root_domain_id}"
}
output "sagemaker_role_arn" {
  description = "ARN da IAM Role AmazonSageMakerProvisioning, ela deve ser adicionada como Data Administrators no Lake Formation."
  value = data.aws_iam_role.roleAmazonSageMaker.arn
}