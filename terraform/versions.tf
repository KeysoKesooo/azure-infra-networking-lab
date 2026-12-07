terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.20"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  # Falls back to the ARM_SUBSCRIPTION_ID environment variable when null
  subscription_id = var.subscription_id

  features {
    resource_group {
      # Allows `terraform destroy` to remove a resource group even if Azure added hidden child resources
      prevent_deletion_if_contains_resources = false
    }
  }
}
