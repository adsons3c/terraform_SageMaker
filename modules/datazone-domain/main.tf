/*
 * Create a SMUS domain and configure resources
 */

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

data "aws_region" "alternate" {
  provider = aws.alternate
}
data "aws_caller_identity" "alternate" {
  provider = aws.alternate
}

data "external" "user_exists" {
  for_each   = toset(var.sso_users)
  depends_on = [awscc_datazone_domain.domain]

  program = [
    "bash", "-c",
    <<EOT
    set -e
    output=$(aws datazone get-user-profile \
      --domain-identifier ${awscc_datazone_domain.domain.domain_id} \
      --user-identifier ${each.value} 2>/dev/null || true)

    if [ -n "$output" ]; then
      user_id=$(echo "$output" | jq -r '.id')
      echo "{\"exists\": \"true\", \"user_identifier\": \"$user_id\"}"
    else
      echo "{\"exists\": \"false\", \"user_identifier\": \"${each.value}\"}"
    fi
    EOT
  ]
}


// deploy in primary account
module "domain_service_roles" {
  source = "../../constructs/create-service-roles"

}

// avoid race condition by forcing domain to be created in series
resource "time_sleep" "wait_after_role_creation" {
  depends_on      = [module.domain_service_roles]
  create_duration = "10s"
}

// create domain in primary account
resource "awscc_datazone_domain" "domain" {
  provider              = awscc
  name                  = var.domain_name
  description           = "Domain Root"
  domain_execution_role = module.domain_service_roles.sagemaker_domain_execution_role_arn
  service_role          = module.domain_service_roles.sagemaker_service_role_arn
  domain_version        = "V2"
  single_sign_on = {
    type            = "IAM_IDC"
    user_assignment = "AUTOMATIC"
  }


  depends_on = [
    time_sleep.wait_after_role_creation
  ]
}

// add SSO users to domain
resource "aws_datazone_user_profile" "sso_users" {
  for_each = {
    for user, info in data.external.user_exists :
    user => info if info.result.exists == false
  }
  domain_identifier = awscc_datazone_domain.domain.domain_id
  user_identifier   = each.key
  user_type         = "SSO_USER"
}

// create RAM share from primary account
resource "awscc_ram_resource_share" "domain_share" {
  provider                  = awscc
  name                      = "DataZone-${awscc_datazone_domain.domain.name}-${awscc_datazone_domain.domain.domain_id}"
  resource_arns             = [awscc_datazone_domain.domain.arn]
  allow_external_principals = true
  permission_arns = [
    "arn:aws:ram::aws:permission/AWSRAMPermissionsAmazonDatazoneDomainExtendedServiceAccess"
  ]
  principals = [
    data.aws_caller_identity.alternate.account_id
  ]
}

// accept RAM share from associated account
// this step can be skipped when using AWS Organizations, as resources will be automatically accepted
# resource "aws_ram_resource_share_accepter" "receiver_accept" {
#   provider  = aws.alternate
#   share_arn = awscc_ram_resource_share.domain_share.arn
# }

// create storage bucket in associated account
resource "aws_s3_bucket" "dzs3_bucket" {
  provider = aws.alternate
  bucket   = "amazon-sagemaker-${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}-${replace(awscc_datazone_domain.domain.domain_id, "dzd_", "")}"
}

// create roles in associated account
// when doing cross-account deployment, the account id will be set to the source account to allow for the domain to call in
module "blueprint_roles" {
  source     = "../../constructs/create-blueprint-roles"
  domain_arn = awscc_datazone_domain.domain.arn
  domain_id  = awscc_datazone_domain.domain.domain_id
  account_id = data.aws_caller_identity.current.account_id
  // deploy in associated account
  providers = {
    aws   = aws.alternate
    awscc = awscc.alternate
  }
  # depends_on = [
  #   aws_ram_resource_share_accepter.receiver_accept
  # ]
}

// enable blueprints for the domain
// If a cross-account association is used, these blueprints will be created in the associated account by specifying the provider
module "blueprints" {
  source                               = "../../constructs/create-blueprint"
  domain_id                            = awscc_datazone_domain.domain.domain_id
  amazon_sage_maker_manage_access_role = module.blueprint_roles.sagemaker_manage_access_role_arn
  amazon_sage_maker_provisioning_role  = module.blueprint_roles.sagemaker_provisioning_role_arn
  dzs3_bucket                          = "s3://${aws_s3_bucket.dzs3_bucket.id}/"
  sage_maker_subnets                   = join(",", var.sagemaker_subnets)
  amazon_sage_maker_vpc_id             = var.sagemaker_vpc_id
  // deploy in associated account
  providers = {
    aws   = aws.alternate
    awscc = awscc.alternate
  }
  // need to accept and associate domain before enabling blueprints
  # depends_on = [
  #   aws_ram_resource_share_accepter.receiver_accept
  # ]
  depends_on = [awscc_datazone_domain.domain]
}

module "blueprint_policy_grants" {
  source         = "../../constructs/create-blueprint-policy-grant"
  domain_id      = awscc_datazone_domain.domain.domain_id
  domain_unit_id = awscc_datazone_domain.domain.root_domain_unit_id

  blueprint_ids = tomap({
    lakehouse_catalog_id             = module.blueprints.lakehouse_catalog_id,
    amazon_bedrock_guardrail_id      = module.blueprints.amazon_bedrock_guardrail_id,
    ml_experiments_id                = module.blueprints.ml_experiments_id,
    tooling_id                       = module.blueprints.tooling_id,
    redshift_serverless_id           = module.blueprints.redshift_serverless_id,
    emr_serverless_id                = module.blueprints.emr_serverless_id,
    workflows_id                     = module.blueprints.workflows_id,
    amazon_bedrock_prompt_id         = module.blueprints.amazon_bedrock_prompt_id,
    data_lake_id                     = module.blueprints.data_lake_id,
    amazon_bedrock_evaluation_id     = module.blueprints.amazon_bedrock_evaluation_id,
    amazon_bedrock_knowledge_base_id = module.blueprints.amazon_bedrock_knowledge_base_id,
    partner_apps_id                  = module.blueprints.partner_apps_id,
    amazon_bedrock_chat_agent_id     = module.blueprints.amazon_bedrock_chat_agent_id,
    amazon_bedrock_function_id       = module.blueprints.amazon_bedrock_function_id,
    amazon_bedrock_flow_id           = module.blueprints.amazon_bedrock_flow_id,
    emr_on_ec2_id                    = module.blueprints.emr_on_ec2_id,
    quick_sight_id                   = module.blueprints.quick_sight_id,
  })
  // deploy in associated account
  providers = {
    aws   = aws.alternate
    awscc = awscc.alternate
  }
}

// project profiles are created in primary account and reference the account where blueprints are located
// in a multi-account configuration, the project profiles are created in the primary account and reference blueprints created in the associated account
module "project_profiles" {
  source = "../../constructs/create_project_profiles"
  // domain to enable project profiles
  domain_id      = awscc_datazone_domain.domain.domain_id
  domain_unit_id = awscc_datazone_domain.domain.root_domain_unit_id
  // account where blueprints are deployed
  account_id = data.aws_caller_identity.alternate.account_id
  region     = data.aws_region.alternate.region
  // blueprint identifiers
  lakehouse_catalog_id             = module.blueprints.lakehouse_catalog_id
  amazon_bedrock_guardrail_id      = module.blueprints.amazon_bedrock_guardrail_id
  ml_experiments_id                = module.blueprints.ml_experiments_id
  tooling_id                       = module.blueprints.tooling_id
  redshift_serverless_id           = module.blueprints.redshift_serverless_id
  emr_serverless_id                = module.blueprints.emr_serverless_id
  workflows_id                     = module.blueprints.workflows_id
  amazon_bedrock_prompt_id         = module.blueprints.amazon_bedrock_prompt_id
  data_lake_id                     = module.blueprints.data_lake_id
  amazon_bedrock_evaluation_id     = module.blueprints.amazon_bedrock_evaluation_id
  amazon_bedrock_knowledge_base_id = module.blueprints.amazon_bedrock_knowledge_base_id
  partner_apps_id                  = module.blueprints.partner_apps_id
  amazon_bedrock_chat_agent_id     = module.blueprints.amazon_bedrock_chat_agent_id
  amazon_bedrock_function_id       = module.blueprints.amazon_bedrock_function_id
  amazon_bedrock_flow_id           = module.blueprints.amazon_bedrock_flow_id
  emr_on_ec2_id                    = module.blueprints.emr_on_ec2_id
  quick_sight_id                   = module.blueprints.quick_sight_id
}


module "project_profile_policy_grant" {
  source         = "../../constructs/create-project-profile-policy-grant"
  domain_id      = awscc_datazone_domain.domain.domain_id
  domain_unit_id = awscc_datazone_domain.domain.root_domain_unit_id
  project_profile_ids = [
    module.project_profiles.sql_analytics_profile_id,
    module.project_profiles.all_capabilities_project_profile_id
  ]
}

locals {
  all_user_profiles = merge(
    {
      for user, info in data.external.user_exists :
      user => {
        exists          = info.result.exists
        user_identifier = info.result.user_identifier
      }
    },
    {
      for user, resource in aws_datazone_user_profile.sso_users :
      user => {
        exists          = true
        user_identifier = resource.user_identifier
      }
    }
  )
}

output "user_profiles" {
  value = local.all_user_profiles
}

// Adding owner to the root domain unit
resource "awscc_datazone_owner" "root_domain_owners" {
  for_each = toset(var.root_domain_owners)

  domain_identifier = awscc_datazone_domain.domain.domain_id
  entity_identifier = awscc_datazone_domain.domain.root_domain_unit_id
  entity_type       = "DOMAIN_UNIT"

  owner = {
    user = {
      user_identifier = each.key
    }
  }

  depends_on = [
    awscc_datazone_domain.domain
  ]
}


// Domains Units 
resource "awscc_datazone_domain_unit" "cogna_root" {
  for_each                      = toset(var.domain_units)
  name                          = each.value
  description                   = "Unidade Filha do Domain Root"
  domain_identifier             = awscc_datazone_domain.domain.domain_id
  parent_domain_unit_identifier = awscc_datazone_domain.domain.root_domain_unit_id
}


// Child domains 
locals {
  domain_units_flat = {
    for item in flatten([
      for group, list in var.dominios_por_grupo : [
        for du in list : {
          name   = du
          group  = group
          parent = var.parent_units[group]
        }
      ]
    ]) :
    item.name => item
  }
}

resource "awscc_datazone_domain_unit" "child_units" {
  for_each = local.domain_units_flat

  name        = each.value.name
  description = "Unidade child do dominio ${each.value.group}"

  domain_identifier             = awscc_datazone_domain.domain.domain_id
  parent_domain_unit_identifier = awscc_datazone_domain_unit.cogna_root[each.value.parent].domain_unit_id
}

locals {
  all_domain_units = merge(
    { for k, v in awscc_datazone_domain_unit.cogna_root : "${k}" => v },
    { for k, v in awscc_datazone_domain_unit.child_units : k => v },
  )
}

// Add de usuários Owners nos dominios
resource "awscc_datazone_owner" "child_domain_owner" {
  for_each = local.all_domain_units

  domain_identifier = awscc_datazone_domain.domain.domain_id
  entity_identifier = each.value.domain_unit_id
  entity_type       = "DOMAIN_UNIT"

  owner = {
    user = {
      user_identifier = "adson.emanuel@compasso.com.br"
    }
  }
}

module "projects" {
  for_each = local.domain_units_flat

  source             = "../../constructs/create_project"
  domain_id          = awscc_datazone_domain.domain.domain_id
  domain_unit_id     = awscc_datazone_domain_unit.child_units[each.key].domain_unit_id
  project_profile_id = module.project_profiles.sql_analytics_profile_id
  name               = each.value.name

  users = [
    for profile in local.all_user_profiles :
    profile.user_identifier
  ]
}
