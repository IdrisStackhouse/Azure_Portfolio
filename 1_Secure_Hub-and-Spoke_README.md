# Secured Hub-and-Spoke Network With Private Azure SQL and Policy Governance

## 1. Overview & Business Problem
Publicly exposed databases and VMs with public IPs are two of the most common cloud breach paths. This project builds an Azure hub-and-spoke network where a web-tier Linux VM can only be reached through Azure Bastion, an Azure SQL Database is only reachable by private IP, and Azure Policy blocks public IP creation so the design can't be undone by accident. 

## 2. Architecture Diagram

| Resource Group| Virtual Network | Address Space | Purpose |
| :--- | :--- | :--- | :--- |
| rg-hub | Hub-Vnet | 10.0.0.0/24 & 10.0.0.0/26 (AzureBastionSubnet)| Hosts Azure Bastion |
| rg-spokes | Web_Spoke-Vnet | 10.1.0.0/24 | Ubuntu-VM (D2als_v6) 10.1.0.4 with no public IP | 
| rg-spokes | Database_Spoke-Vnet | 10.2.0.0/24, 10.2.0.0/27 (Private Endpoint Subnet) | Hosts Azure SQL Private Endpoint |
| rg-spokes | is-portfolio-sqlserver (private endpoint) | East US, 10.2.0.4 | Private entry point to portfolio-sqlserever |
| rg-spokes | portfolio-sqlserver/portfolio-sqldb | Central US, free offer, public network access disabled  | Azure SQL Database |
| rg-spokes | privatelink.database.windows.net | Private DNS zone, lionked to both spoke Vnets | Resolves the SQL name to 10.2.0.4 |
| rg-spokes | nsg-web-spoke, nsg-database-spoke | Attached to the spoke subnets | Subnet-level filtering |

|Vnet Peerings| 
| :--- |
 peer-hub-to-web/peer-web-to-hub 
peer-hub-to-database/peer-database-to-hub
peer-web-to-database/peer-database-to-web

### Traffic Flow
1. An admin connects to the VM through Bastion over the Hub-to_Web peering. The nsg-web-spoke allows only TCP 22 from the Bastion Subnet (10.0.0.0/26)
2. The VM resolves portfolio-sqlserver.database.windows.net through a CNAME, and the Private DNS zone returns the private endpoint's IP of 10.2.0.4.
3. The VM reaches the endpoint on TCP 1433 over the Web-to-Database peering. The nsg-database-spoke only allows 10.2.0.0/24 on port 1433 and denies everything else inbound. Database-Spoke-Subnet's private endpoint network policy is set to Network Security Groups. 
4. Azure Policy deny_public_ip-spokes denies Microsoft.Network/publicIPAdresses in rg-spokes. Bastion lives in rg-hub, wehre the policy does not apply. 

## 3. Security & Least Privilege Controls

## 4.Troubleshooting & Lessons Learned