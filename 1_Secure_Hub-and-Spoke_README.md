# Secured Hub-and-Spoke Network With Private Azure SQL and Policy Governance

## 1. Overview & Business Problem
Publicly exposed databases and VMs with public IPs are two of the most common cloud breach paths. This project builds an Azure hub-and-spoke network where a web-tier Linux VM can only be reached through Azure Bastion, an Azure SQL Database is only reachable by private IP, and Azure Policy blocks public IP creation so the design can't be undone by accident. 

## 2. Architecture Diagram

| Resource Group| Virtual Network | Address Space | Purpose |
| :--- | :--- | :--- | :--- |
| rg-hub | Hub-Vnet | 10.0.0.0/24 & 10.0.0.0/26 (AzureBastionSubnet)| Hosts Azure Bastion |
| rg-spokes | Web_Spoke-Vnet | 10.1.0.0/24 | Ubuntu-VM (D2als_v6) with no public IP | 
| rg-spokes | Database_Spoke-Vnet | 10.2.0.0/24, 10.2.0.0/27 (Private Endpoint Subnet) | Azure SQL Private Endpoint |

## Traffic Flow

## 3. Security & Least Privilege Controls

## 4.Troubleshooting & Lessons Learned