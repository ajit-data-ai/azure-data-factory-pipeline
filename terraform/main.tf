terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.90"
    }
  }
  backend "azurerm" {
    resource_group_name  = "tfstate-rg"
    storage_account_name = "tfstateaccount"
    container_name       = "tfstate"
    key                  = "adf-pipeline.tfstate"
  }
}

provider "azurerm" {
  features {}
}

variable "location"       { default = "eastus" }
variable "env"            { default = "prod" }
variable "project_prefix" { default = "salespipeline" }

locals {
  name = "${var.project_prefix}-${var.env}"
}

# Resource Group
resource "azurerm_resource_group" "rg" {
  name     = "${local.name}-rg"
  location = var.location
}

# ADLS Gen2 (primary data lake)
resource "azurerm_storage_account" "adls" {
  name                     = replace("${local.name}adls", "-", "")
  resource_group_name      = azurerm_resource_group.rg.name
  location                 = azurerm_resource_group.rg.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  account_kind             = "StorageV2"
  is_hns_enabled           = true  # hierarchical namespace = ADLS Gen2
}

resource "azurerm_storage_data_lake_gen2_filesystem" "raw" {
  name               = "raw"
  storage_account_id = azurerm_storage_account.adls.id
}

resource "azurerm_storage_data_lake_gen2_filesystem" "curated" {
  name               = "curated"
  storage_account_id = azurerm_storage_account.adls.id
}

# Azure Synapse Analytics workspace
resource "azurerm_synapse_workspace" "synapse" {
  name                                 = "${local.name}-synapse"
  resource_group_name                  = azurerm_resource_group.rg.name
  location                             = azurerm_resource_group.rg.location
  storage_data_lake_gen2_filesystem_id = azurerm_storage_data_lake_gen2_filesystem.curated.id
  sql_administrator_login              = "sqladmin"
  sql_administrator_login_password     = var.synapse_sql_password

  identity {
    type = "SystemAssigned"
  }
}

variable "synapse_sql_password" {
  sensitive = true
}

# Synapse SQL Pool (dedicated)
resource "azurerm_synapse_sql_pool" "pool" {
  name                 = "salespool"
  synapse_workspace_id = azurerm_synapse_workspace.synapse.id
  sku_name             = "DW100c"
  create_mode          = "Default"
}

# Azure Data Factory
resource "azurerm_data_factory" "adf" {
  name                = "${local.name}-adf"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location

  identity {
    type = "SystemAssigned"
  }
}

# Grant ADF managed identity access to ADLS
resource "azurerm_role_assignment" "adf_adls" {
  scope                = azurerm_storage_account.adls.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_data_factory.adf.identity[0].principal_id
}

# Daily trigger: run at 02:00 UTC
resource "azurerm_data_factory_trigger_schedule" "daily" {
  name            = "DailyIngestTrigger"
  data_factory_id = azurerm_data_factory.adf.id
  pipeline_name   = "IngestSalesFromBlob"
  interval        = 1
  frequency       = "Day"
  start_time      = "2026-01-01T02:00:00Z"

  pipeline_parameters = {
    runDate = "@trigger().scheduledTime"
  }
}

output "adf_id"          { value = azurerm_data_factory.adf.id }
output "synapse_endpoint" { value = azurerm_synapse_workspace.synapse.connectivity_endpoints["sql"] }
output "adls_name"        { value = azurerm_storage_account.adls.name }
