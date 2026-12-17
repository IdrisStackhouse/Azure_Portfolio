# Secured Hub-and-Spoke Network With Private Azure SQL and Policy Governance

## 1. Overview & Business Problem
Publicly exposed databases and VMs with public IPs are two of the most common cloud breach paths. This project builds an Azure hub-and-spoke network where a web-tier Linux VM can only be reached through Azure Bastion, an Azure SQL Database is only reachable by private IP, and Azure Policy blocks public IP creation so the design can't be undone by accident. 