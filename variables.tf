variable "domain_names" {
  description = "Lista de nomes dos domínios DataZone a criar"
  type        = list(string)
}

variable "sagemaker_subnets" {
  description = "A list of subnets within the sagemaker VPC"
  type        = list(string)
}

variable "sagemaker_vpc_id" {
  description = "The VPC ID of the sagemaker VPC"
  type        = string
}

variable "sso_users" {
  description = "SSO users to add to the domain"
  type        = list(string)
}

variable "root_domain_owners" {
  description = "Root domain owners"
  type        = list(string)
}

variable "domain_units" {
  description = "Name of the DataZone domain"
  type        = list(string)
}

variable "parent_units" {
  description = "Mapeamento de domínios para suas unidades parent"
  type        = map(string)
}

variable "dominios_por_grupo" {
  description = "Mapeamento de grupos para suas listas de domínios"
  type        = map(list(string))
}
