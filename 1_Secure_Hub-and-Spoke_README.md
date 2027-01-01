# Secured Hub-and-Spoke Network With Private Azure SQL and Policy Governance

## 1. Overview & Business Problem
Publicly exposed databases and VMs with public IPs are two of the most common cloud breach paths. This project builds an Azure hub-and-spoke network where a web-tier Linux VM can only be reached through Azure Bastion, an Azure SQL Database is only reachable by private IP, and Azure Policy blocks public IP creation so the design can't be undone by accident. 

<b>Skills Shown:</b> network segmentation, Vnet peering, NSGs, Private Endpoint and Private DNS, Azure Bastion, Azure Policy, layered troubleshooting, cost control

#### Resource Key

| Name in Project | Type | Role in the Design |
|:---|:---|:---|
| `Hub-Vnet` / `AzureBastionSubnet` | Virtual Network / Subnet | The hub. Hosts Bastion and peers to both spokes. |
| `Web_Spoke-Vnet` / `Web_Spoke-Subnet` | Virtual Network / Subnet | The Web tier. Hosts the Ubuntu VM. |
| `Database_Spoke-Vnet` / `Database_Spoke-Subnet` | Virtual Network / Subnet | The Database tier. Hosts the SQL private endpoint. |
| `Ubuntu-VM` | Virtual Machine | The test host in the Web tier. Used to run `nslookup` and `nc`. |
| `ubuntu-vm25` | Network Interface | The Ubuntu-VM's NIC. Effective routes are read here. |
| `AzureBastion` | Bastion Host | Admin access to the VM without giving the VM a public IP. Deployed only for validation. |
| `portfolio-sqlserver` / `portfolio-sqldb` | Azure SQL Server / Database | The database service (free offer, public access disabled). |
| `is-portfolio-sqlserver` | Private Endpoint | The private entry point to the SQL server (10.2.0.4). |
| `privatelink.database.windows.net` | Private DNS Zone | Resolves the SQL name to the private endpoint's IP. |
| `nsg-web-spoke` / `nsg-database-spoke` | Network Security Group | Subnet-level filtering for each spoke. |
| `Ubuntu-VM-nsg` | Network Security Group | NIC-level NSG created with the Ubuntu-VM. Default rules only. |
| `deny_public_ip-spokes` | Azure Policy Assignment | Denies public IP creation in the resource group `rg-spokes`. |

## 2. Architecture Diagram

| Resource Group| Virtual Network | Address Space | Purpose |
| :--- | :--- | :--- | :--- |
| rg-hub | Hub-Vnet | 10.0.0.0/24 & 10.0.0.0/26 (AzureBastionSubnet)| Hosts Azure Bastion |
| rg-spokes | Web_Spoke-Vnet | 10.1.0.0/24 | Ubuntu-VM (D2als_v6) 10.1.0.4 with no public IP | 
| rg-spokes | Database_Spoke-Vnet | 10.2.0.0/24, 10.2.0.0/27 (Private Endpoint Subnet) | Hosts Azure SQL Private Endpoint |
| rg-spokes | is-portfolio-sqlserver (private endpoint) | East US, 10.2.0.4 | Private entry point to portfolio-sqlserver |
| rg-spokes | portfolio-sqlserver/portfolio-sqldb | Central US, free offer, public network access disabled  | Azure SQL Database |
| rg-spokes | privatelink.database.windows.net | Private DNS zone, linked to both spoke Vnets | Resolves the SQL name to 10.2.0.4 |
| rg-spokes | nsg-web-spoke, nsg-database-spoke | Attached to the spoke subnets | Subnet-level filtering |

<b>Vnet Peerings:</b><br>
peer-hub-to-web/peer-web-to-hub<br>
peer-hub-to-database/peer-database-to-hub<br>
peer-web-to-database/peer-database-to-web

### Traffic Flow
1. An admin connects to the VM through Bastion over the Hub-to_Web peering. The `nsg-web-spoke` allows only TCP 22 from the Bastion Subnet (10.0.0.0/26)
2. The VM resolves `portfolio-sqlserver.database.windows.net` through a CNAME, and the Private DNS zone returns the private endpoint's IP of 10.2.0.4.
3. The VM reaches the endpoint on TCP 1433 over the Web-to-Database peering. The `nsg-database-spoke` only allows 10.2.0.0/24 on port 1433 and denies everything else inbound. Database-Spoke-Subnet's private endpoint network policy is set to Network Security Groups. 
4. Azure Policy `deny_public_ip-spokes` denies `Microsoft.Network/publicIPAdresses` in `rg-spokes`. Bastion lives in rg-hub, where the policy does not apply. 

### Design Decisions
* <b>SQL Server in Central US, Network in EAST US.</b> My subscription wouldn't allow me to create the server in the EAST US, so I had to create it in Central US. The private endpoint has to be in the same region as the Vnet, but the server it points to can be somewhere else. 
* <b>DNS built by hand.</b> I chose not to use the endpoint wizard's DNS integration so that I could create the zone, A record and the Vnet links myself. The wizard links only the endpoint's own Vnet, which is not where the lookup runs in this design
* <b>Run Command for most tests.</b> Run command goes through the Ubuntu-VM, so that I could test DNS and port 1433 without paying for Bastion. I reserved Bastion for the final SSH session. 
* <b>Blocked case Simulated.</b> I proved the NSG blocks unauthorized traffic by changing the allow rule's source range. 

## 3. Security & Least Privilege Controls
| Threat/Risk Vector | Control Implemented | Verification Method |
| :--- | :--- | :--- |
|<b>Public Database Exposure</b>| Public network access disabled on `portfolio-sqlserver`. Private Endpoint and Private DNS zone linked to the Web spoke | `nslookup` from the Ubuntu-VM resolves the FQDN to 10.2.0.4 |
|<b>Brute Force SSH/RDP</b>| No public IP on the ubuntu-vm25 NIC: `nsg-web-spoke` allows SSH only from the Bastion subnet, and Ubuntu-VM acceots SSH key authentication only | ubuntu-vm25 NIC shows no public IP. `sshd -T` on Ubuntu-VM shows `passwordauthentication no` |
|<b>Lateral Movement</b>| NSG-Database-Spoke allows only TCP 1433 from 10.1.0.0/24 and denies other inbound traffic. Private endpoint network policy enabled | `nc -zv -w 5 10.2.0.4 1433` - scan for a listening open port without sending data, and print a detailed status with a 5-second timeout to 10.2.0.4 over 1433 MSSQL/AzureSQL. Succeeded from the WebVM With the allow rule' source changed to 10.9.9.0/24, the connection timed out |
|<b>Accidental Public IP Misconfiguration</b>| Azure Policy `deny_public_ip-spokes` | Create a standalone Public IP in rg-spokes returned `RequestDisallowedByPolicy` error |

## 4.Troubleshooting & Lessons Learned
For each issue I note whether I hit it while building or reproduced it deliberately to practice diagnosis.

<b>Issue 1: Bastion deployment denied by policy</b> [reproduced on purpose]
* <u>Ticket Summary</u>: "Deploying the management host fails with a policy error. Nobody can administer the virtual machine."
* <u>Symptom</u>: Validation failed when creating Bastion in rg-hub:
    ```
    "code": "RequestDissallowedByPolicy",
    "target:: "Hub-Vnet-IPv4",
    "message": "Resource 'Hub-Vnet-IPv4' was dissallowed by policy. Reasons: 'Public IPs are not allowed in this resource group.'"
    ```
* <u>Root Cause</u>: Bastion needs a public IP resource. I assigned the deny policy to the rg-hub which includes the Bastion. The denied resource was the public IP address, not the Bastion itself.
* <u>Resolution</u>: Removed `deny_public_ip-hub` from `rg-hub`, and assigned `deny_public_ip-spokes` to `rg-spokes`.
* <u>Lesson learned</u>: Policy scope is part of the design. An assignment applies to everything inside its scope, so assigning the deny policy to rg-hub meant Bastion's public IP inherited it and was denied. Assigning the policy/policy scope to rg-spokes, where the VM lived, fixed it.
* <u>Evidence</u>: Policy scope before-and-after, the activity log entry, the error text, and the assignments list with no policy on rg-hub
* <u>Note</u>: I created the first assignment six daays before I tested it, so I can't say how long enforcement takes to start. 

<b>Issue 2: Ubuntu-VM could not reach the SQL private endpoint</b> [reproduced on purpose]

* <u>Ticket Summary</u>: "The web server can't connect to the database, though both are running."
* <u>Symptom</u>: The connection from the Ubuntu-VM to the endpoint timed out. With the Web-to-Database peering deleted, I received the error:
    ```
    nc: connect to 10.2.0.4 port 1433 (tcp) timed out: Operation now in progress
    ```
* <u>Root Cause</u>: Both spokes were peered to the hub but not to each other. The hub has no gateway or firewall to forward traffic between them, and Vnet peering is non-transitive, meaning traffic from one spoke can't pass through the hub to the other. The Web spoke had no route to 10.2.0.0/24. In this design, the spokes need direct peering.
* <u>Resolution</u>: Recreated `peer-web-to-database` and `peer-database-to-web`. Effective routes on the VM's NIC show 10.2.0.0/24 with the next hop type Vnet peering, and `nc` succeeds again.
* <u>Lesson learned</u>: A timeout (silent drop) points to routing or filtering. "Connection refused" would point at the service.
* <u>Evidence</u>: Peering lists before and after, effective routes before and after, and the `nc` timeout and success.

<b>Issue 3: SQL name resolved to a public address</b> [reproduced on purpose]

* <u>Ticket Summary</u>: "The app is trying to reach the database over the public internet instead of the private network."
* <u>Symptom</u>: `nslookup` from the Ubuntu-VM followed the CNAME chain through `privatelink.database.windows.net` and `trafficmanager.net` and ended at 20.40.228.131, a public Microsoft address for Azure SQL, not my private endpoint. `nc` to 10.2.0.4 on 1433 succeeded in the same run, so the network path was fine.
* <u>Root Cause</u>: The Private DNS zone was linked *only* to `Database_Spoke-Vnet`, but the lookup runs from `Web_Spoke-Vnet`. Without a link, the Web spoke couldn't see the zone's A record, so the lookup fell through to public DNS and returned the Microsoft public address instead of 10.2.0.4.
* <u>Resolution</u>: Added a virtual network link (`link-web-spoke`) from the zone to `Web_Spoke-Vnet`, then ran `sudo resolvectl flush-caches`. `nslookup` now returns 10.2.0.4.
* <u>Lesson learned</u>: Routing worked and DNS didn't, so test each layer separately. DNS decides whether the private endpoint is actually used.
* <u>Evidence</u>: `nslookup` before and after, and the VNet links list showing both 'Completed.'

<b>Issue 4: NSG deny rule had no effect on the private endpoint</b> [hit naturally while testing]
* <u>Ticket summary</u>: "A network block I configured is not stopping unauthorized traffic."
* <u>Symptom</u>: With the allow rule's source changed to 10.9.9.0/24 (so the Ubuntu-VM no longer matched) `nc -zv -w 5 10.2.0.4 1433` still succeeded
* <u>Root cause</u>: The Private Endpoint Network Policy on Database_Spoke-Subnet was disabled, so NSG rules were not applied to the traffic to the endpoint. 
* <u>Resolution</u>: Database_Spoke-Vnet
* <u>Lesson learned</u>: Verify a control by trying to break it. A passing test only means something if a failing test was possible.
* <u>Evidence</u>: Rules list with 10.9.9.0/24 the `nc` success before the fix, the subnet setting, the `nc` timeout after, and the restored rules and success/

<b>Other things I ran into:</b>
* The VM size I planned (B1s) was not available because of a CPU quota, so I used Standard_D2als_v6 instead.
* The first VM deployment gave the NIC a public IP, which I disassociated. 
* The Bastion wizard defaulted to Premium SKU and a new Vnet, so I changed it to Basic and Hub-Vnet before deploying
* The policy wizard showed an expired access token error that looked like a configuration problem. Refreshing and signing in fixed it. 

## 5. FinOps: Cost & Cleanup Strategy

Rates below are **effective rates from Cost Management** (billed cost divided by usage for that meter), not public list prices.

| Resource / Component | Billing Model & Effective Rate | FinOps Guardrail Applied | Observed cost (12/31) |
| :--- | :--- | :--- | :--- |
| **Budget (`AZ-104`)** | $15.00 per month, set at the billing-account scope | Cost alerts at 50%, 80%, 90% and 100%, plus a 110% forecast alert, set before any resource was created. **[confirm thresholds in Budgets > alert conditions]** | $6.42 of $15.00 used |
| **Private endpoint** | $0.010 per hour while it exists (about $7.30 per month if left running) | Deleted with the resource group after testing. It keeps billing until then, even when the VM is off. | $2.60 (259.9 hours) |
| **Linux VM (Standard_D2als_v6)** | $0.080 per hour while running | Auto-shutdown enabled, 7:00 PM Eastern, with an email notice beforehand. Stopped between sessions. | $2.06 (25.6 hours) |
| **Managed disk (Standard SSD, E4)** | $2.40 per month, billed even while the VM is stopped | Deleted with the resource group. | $1.01 disk + $0.02 operations |
| **Azure Bastion (Basic)** | $0.190 per hour while provisioned | Deployed for validation only and deleted right after. Deployed 12/18 (used), 12/20 (not needed) and 12/31 (final session). **[verify dates in the rg-hub Activity log]** | $0.30 (1.6 hours) |
| **Bastion public IP (Standard, static)** | $0.005 per hour while the resource exists | Deleted after Bastion. **[confirm: see note below]** | $0.26 (52.3 hours) |
| **Private DNS zone** | $0.50 per month per zone, plus $0.40 per million queries | Deleted with the resource group. | $0.17 |
| **Azure SQL Database** | Free offer, $0 within limits | Overage billing disabled; auto-pauses at the free limit. | $0.00 (meters `1 vCore - Free` and `General Purpose Data Stored - Free`) |
| **Peering and other data transfer** | Per GB | Kept small by testing with `nc` and `nslookup` only. | Under $0.01 each |

**Cost to date:** **$6.42** for December as of 12/31 (forecast $6.47), against the $15.00 budget. Cost data lags by several hours, so the final figure will be slightly higher. **[update after cleanup]**

| Resource group | Cost |
| :--- | :--- |
| `rg-spokes` | $5.89 |
| `rg-hub` | $0.53 |

### What the bill showed

- **The private endpoint was the largest single cost** at $2.60, about 40% of the total and the bulk of the $2.86 Virtual Network line. It bills every hour until it is deleted, whether or not anything is using it.
- **Stopping the VM does not stop the bill.** Auto-shutdown deallocates the VM, which ends its compute charge, but the disk and the private endpoint keep billing. Only deleting the resource groups ends those.
- **The VM ran only 25.6 hours in total** across the whole build, because it was stopped between sessions.
- **Bastion stayed cheap** at 1.6 billed hours in total, because each session was short and it was deleted the same day.
- **The public IP billed far longer than Bastion did** (52.3 hours vs 1.6 hours). **[confirm and rewrite: if the IP stayed after Bastion was deleted on 12/18, say so here. A public IP bills on its own, even with no Bastion attached, so it has to be deleted along with Bastion.]**
- **SQL cost nothing.** The Cost Management meters show the free offer applied and nothing was billed.

### Cleanup

Delete `rg-hub` and `rg-spokes`, then confirm with `az group list` and a Cost Management check. **[pending]**

**Evidence:**
- `finops_cost-by-meter.png`
- `finops_cost-by-service_sql-free.png`
- `finops_cost-chart_budget.png`
- `finops_cost-by-resource-group.png`
- `finops_vm_auto-shutdown.png`

## 6. Support Tooling
* <b>Network Watcher Evidence</b> 
* <b>Run Commands:</b> used throughout for `nslookup` and `nc`
* <b>Script:</b> `scripts/audit-network.ps1`
* <b>Tickets:</b> issues 1 to 4 filed as GitHub issues using the ticket template