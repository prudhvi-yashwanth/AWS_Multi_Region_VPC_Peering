variable "cidr_block" {
  type = string
}

variable "subnet_cidr" {
  type = string
}

variable "name" {
  type = string
}

variable "availability_zone" {
  type    = string
  default = null
}