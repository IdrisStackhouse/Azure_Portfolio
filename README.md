# Secured Hub-and-Spoke Network With Private Azure SQL and Policy Governance

**At a glance**

* **Built:** a hub-and-spoke network to show how a database and a VM can be kept off the public internet by design. The Ubuntu VM has no public IP and is reachable only through Azure Bastion. Azure SQL is reachable only through a private endpoint with Private DNS, and Azure Policy denies public IPs in rg-spokes.
* **Proof:** I hit or reproduced four failures and diagnosed each one layer by layer. They're filed as tickets ([Issues #1 to #4](https://github.com/IdrisStackhouse/azure-p1-secure-hub-spoke/issues)).
* **Cost:** $8.36 of a $15 budget. Everything was deleted on 1/1/2027, and the cleanup is confirmed.
* **Jump to:** [Diagram](#2-architecture-diagram) · [Troubleshooting](#4-troubleshooting--lessons-learned) · [FinOps](#5-finops-cost--cleanup-strategy) · [What I'd do differently](#7-what-id-do-differently)

## 1. Overview & Business Problem
Publicly exposed databases and VMs with public IPs are two of the most common cloud breach paths. This project builds an Azure hub-and-spoke network where a web-tier Linux VM can only be reached through Azure Bastion, an Azure SQL Database is only reachable by private IP, and Azure Policy blocks public IP creation so the design can't be undone by accident. 

<b>Skills Shown:</b> network segmentation, VNet peering, NSGs, Private Endpoint and Private DNS, Azure Bastion, Azure Policy, layered troubleshooting, cost control

### Why I Built This

I built this to practice the part that actually matters in support: proving that traffic is blocked where it should be, allowed only where it has to be, and diagnosing failures when DNS, NSGs, or Azure Policy get in the way. Doing the Private DNS setup by hand and running negative tests forced me to isolate issues layer by layer instead of guessing.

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

![Architecture diagram: Hub-Vnet peered to Web_Spoke-Vnet and Database_Spoke-Vnet, with Azure Bastion, NSGs, a private endpoint to Azure SQL and a Private DNS zone](./docs/architecture-diagram.png)

| Resource Group | Virtual Network | Address Space | Purpose |
| :--- | :--- | :--- | :--- |
| rg-hub | Hub-Vnet | 10.0.0.0/24 & 10.0.0.0/26 (AzureBastionSubnet)| Hosts Azure Bastion |
| rg-spokes | Web_Spoke-Vnet | 10.1.0.0/24 | Ubuntu-VM (D2als_v6) 10.1.0.4 with no public IP | 
| rg-spokes | Database_Spoke-Vnet | 10.2.0.0/24, 10.2.0.0/27 (Database_Spoke-Subnet) | Hosts Azure SQL Private Endpoint |
| rg-spokes | is-portfolio-sqlserver (private endpoint) | East US, 10.2.0.4 | Private entry point to portfolio-sqlserver |
| rg-spokes | portfolio-sqlserver/portfolio-sqldb | Central US, free offer, public network access disabled  | Azure SQL Database |
| rg-spokes | privatelink.database.windows.net | Private DNS zone, linked to both spoke VNets | Resolves the SQL name to 10.2.0.4 |
| rg-spokes | nsg-web-spoke, nsg-database-spoke | Attached to the spoke subnets | Subnet-level filtering |

<b>VNet Peerings:</b><br>
peer-hub-to-web/peer-web-to-hub<br>
peer-hub-to-database/peer-database-to-hub<br>
peer-web-to-database/peer-database-to-web

### Traffic Flow

| Step | From → To | Protocol / Port | What allows it |
| :--- | :--- | :--- | :--- |
| 1. Admin access | Admin → Bastion → Ubuntu-VM, over the Hub-to-Web peering | SSH, TCP 22 | `nsg-web-spoke` allows only TCP 22 from the AzureBastionSubnet (10.0.0.0/26). |
| 2. Name lookup | Ubuntu-VM → Private DNS zone | DNS | The VM resolves `portfolio-sqlserver.database.windows.net` through a CNAME, and the Private DNS zone returns the private endpoint's IP of 10.2.0.4. |
| 3. Database connection | Ubuntu-VM → private endpoint, over the Web-to-Database peering | TCP 1433 | `nsg-database-spoke` only allows 10.1.0.0/24 (Web_Spoke-Subnet) on port 1433 and denies everything else inbound. |

Database_Spoke-Subnet's private endpoint network policy is set to Network Security Groups, so the NSG rules apply to the private endpoint.

### Design Decisions
* <b>SQL Server in Central US, Network in East US.</b> My subscription wouldn't allow me to create the server in East US, so I had to create it in Central US. The private endpoint has to be in the same region as the VNet, but the server it points to can be somewhere else. 
* <b>DNS built by hand.</b> I chose not to use the endpoint wizard's DNS integration so that I could create the zone, A record and the VNet links myself. The wizard links only the endpoint's own VNet, which is not where the lookup runs in this design.
* <b>Run Command for most tests.</b> Run Command goes through the Ubuntu-VM, so that I could test DNS and port 1433 without paying for Bastion. I reserved Bastion for the final SSH session. 
* <b>Blocked case simulated.</b> I proved the NSG blocks unauthorized traffic by changing the allow rule's source range. 
* <b>Azure Policy `deny_public_ip-spokes`.</b> It denies `Microsoft.Network/publicIPAddresses` in `rg-spokes`. Bastion lives in rg-hub, where the policy does not apply. Azure Bastion requires a public IP address so that external users can reach it and access the private resources in rg-spokes.
* <b>Direct spoke-to-spoke peering.</b> VNet peering doesn't allow traffic to pass through Hub-Vnet between Database_Spoke-Vnet and Web_Spoke-Vnet, so they need to be peered directly to communicate (see section 7). 

## 3. Security & Least Privilege Controls
| Threat/Risk Vector | Control Implemented | Verification Method |
| :--- | :--- | :--- |
|<b>Public Database Exposure</b>| Public network access disabled on `portfolio-sqlserver`. Private Endpoint and Private DNS zone linked to the Web spoke | `nslookup` from the Ubuntu-VM resolves the FQDN to 10.2.0.4 ([screenshot](evidence/t3-fixed.png)). Public network access shows Disabled ([screenshot](evidence/evidence_sql_public-access-disabled.png)) |
|<b>Brute Force SSH</b>| No public IP on the ubuntu-vm25 NIC: `nsg-web-spoke` allows SSH only from the Bastion subnet, and Ubuntu-VM accepts SSH key authentication only | ubuntu-vm25 NIC shows no public IP ([screenshot](evidence/nsg_vm_nic-association.png)). `sshd -T` on Ubuntu-VM shows `passwordauthentication no` ([screenshot](evidence/t-ssh_passwordauth-disabled.png)) |
|<b>Lateral Movement</b>| nsg-database-spoke allows only TCP 1433 from 10.1.0.0/24 and denies other inbound traffic. Private endpoint network policy enabled | `nc -zv -w 5 10.2.0.4 1433` - <i>(-z)</i> scans for a listening open port without sending data, <i>(-v)</i> prints a detailed status, and <i>(-w 5)</i> with a 5-second timeout to 10.2.0.4 over 1433 MSSQL/AzureSQL. Succeeded from the Ubuntu-VM ([screenshot](evidence/t4_positive_nc-success.png)). With the allow rule's source changed to 10.9.9.0/24, the connection timed out ([screenshot](evidence/t4_after_nc-blocked.png)) |
|<b>Accidental Public IP Misconfiguration</b>| Azure Policy `deny_public_ip-spokes` | Creating a standalone Public IP in rg-spokes returned `RequestDisallowedByPolicy` error ([screenshot](evidence/policy_spokes_public-ip-denied.png)) |

**Evidence for the controls above**

<details>
<summary>Security control evidence (7 screenshots)</summary>

#### Public Database Exposure

**1. Private endpoint `is-portfolio-sqlserver`: connection status Approved (auto-approved)**

![Private endpoint `is-portfolio-sqlserver`: connection status Approved (auto-approved)](evidence/evidence_endpoint_approved.png)

#### Brute Force SSH

**1. `nsg-web-spoke` inbound rules: SSH (22) allowed only from 10.0.0.0/26, everything else denied at 4096**

![`nsg-web-spoke` inbound rules: SSH (22) allowed only from 10.0.0.0/26, everything else denied at 4096](evidence/nsg_web_rules.png)

**2. `nsg-web-spoke` associated with `Web_Spoke-Subnet`**

![`nsg-web-spoke` associated with `Web_Spoke-Subnet`](evidence/nsg_web_association.png)

**3. `Web_Spoke-Vnet` subnets list showing `nsg-web-spoke` on `Web_Spoke-Subnet`**

![`Web_Spoke-Vnet` subnets list showing `nsg-web-spoke` on `Web_Spoke-Subnet`](evidence/nsg_web_vnet-security-group.png)

#### Final SSH session through Bastion

**1. SSH through Bastion to Ubuntu-VM: `nslookup` returns 10.2.0.4 and `nc` on 1433 succeeds**

![SSH through Bastion to Ubuntu-VM: nslookup returns 10.2.0.4 and nc on 1433 succeeds](evidence/final_bastion-ssh-session.png)

#### Lateral Movement (test results are under Issue 4)

**1. `nsg-database-spoke` inbound rules: TCP 1433 allowed only from 10.1.0.0/24, everything else denied at 4096**

![`nsg-database-spoke` inbound rules: TCP 1433 allowed only from 10.1.0.0/24, everything else denied at 4096](evidence/nsg_database_rules.png)

**2. `nsg-database-spoke` associated with `Database_Spoke-Subnet`**

![`nsg-database-spoke` associated with `Database_Spoke-Subnet`](evidence/nsg_database_association.png)

</details>

## 4. Troubleshooting & Lessons Learned
For each issue I note whether I hit it while building or reproduced it deliberately to practice diagnosis.

| Issue | Symptom | Layer | Root cause | Fix |
| :--- | :--- | :--- | :--- | :--- |
| 1 | Bastion deployment denied | Governance (Azure Policy) | The deny policy was scoped to `rg-hub`, so Bastion's public IP was blocked | Moved the policy to `rg-spokes` |
| 2 | Timeout from the VM to the SQL private endpoint | Routing (VNet peering) | Peering is non-transitive and the spokes were not peered to each other | Recreated the spoke-to-spoke peerings |
| 3 | SQL name resolved to a public address | Name resolution (DNS) | Private DNS zone only linked to Database_Spoke-Vnet, not Web_Spoke-Vnet | Added a virtual network link from the Private DNS zone to Web_Spoke-Vnet |
| 4 | Traffic to the private endpoint still succeeded after I changed the NSG to block it | Filtering (NSG) | Private endpoint network policy on Database_Spoke-Subnet was disabled | Set the private endpoint network policy on Database_Spoke-Subnet to Network security groups |

<details>
<summary><b>Issue 1: Bastion deployment denied by policy</b> [reproduced on purpose]</summary>

* <u>Ticket</u>: [GitHub Issue #1](https://github.com/IdrisStackhouse/azure-p1-secure-hub-spoke/issues/1)
* <u>Ticket Summary</u>: "Deploying the management host fails with a policy error. Nobody can administer the virtual machine."
* <u>Symptom</u>: Validation failed when creating Bastion in rg-hub:
    ```
    "code": "RequestDisallowedByPolicy",
    "target": "Hub-Vnet-IPv4",
    "message": "Resource 'Hub-Vnet-IPv4' was disallowed by policy. Reasons: 'Public IPs are not allowed in this resource group.'"
    ```
* <u>Root Cause</u>: Bastion needs a public IP resource. I assigned the deny policy to the rg-hub which includes the Bastion. The denied resource was the public IP address, not the Bastion itself.
* <u>Resolution</u>: Removed `deny_public_ip-hub` from `rg-hub`, and assigned `deny_public_ip-spokes` to `rg-spokes`.
* <u>Lesson learned</u>: Policy scope is part of the design. An assignment applies to everything inside its scope, so assigning the deny policy to rg-hub meant Bastion's public IP inherited it and was denied. Assigning the policy to rg-spokes, where the VM lived, fixed it.
* <u>Evidence</u>: Policy scope before-and-after, the activity log entry, the error text, and the assignments list with no policy on rg-hub.
* <u>Note</u>: I created the first assignment six days before I tested it, so I can't say how long enforcement takes to start. 

<details>
<summary>Screenshots for Issue 1 (9)</summary>

**1. `rg-hub` before the test: only `Hub-Vnet`, no Bastion**

![`rg-hub` before the test: only `Hub-Vnet`, no Bastion](evidence/t1_bastion_deleted_before.png)

**2. Assigning the "Not allowed resource types" policy at the `rg-hub` scope**

![Assigning the "Not allowed resource types" policy at the `rg-hub` scope](evidence/t1_policy_scope-before.png)

**3. Assignments list with the deny policy assigned to `rg-hub`**

![Assignments list with the deny policy assigned to `rg-hub`](evidence/t1-deny_pubIP-before.png)

**4. Creating Bastion fails validation: `InvalidTemplateDeployment`, a policy violation**

![Creating Bastion fails validation: `InvalidTemplateDeployment`, a policy violation](evidence/t1_failed_validation-2.png)

**5. Activity log: `Validate Deployment` failed on 12/26 at 9:13:30 PM**

![Activity log: `Validate Deployment` failed on 12/26 at 9:13:30 PM](evidence/t1_failed_validation.png)

**6. Error JSON: `RequestDisallowedByPolicy` on `Hub-Vnet-IPv4`, "Public IPs are not allowed in this resource group"**

![Error JSON: `RequestDisallowedByPolicy` on `Hub-Vnet-IPv4`, "Public IPs are not allowed in this resource group"](evidence/t1_error_json.png)

**7. Assignments list after removing the policy from `rg-hub`**

![Assignments list after removing the policy from `rg-hub`](evidence/t1_scope_removed.png)

**8. `deny_public_ip-spokes` assigned to `rg-spokes`**

![`deny_public_ip-spokes` assigned to `rg-spokes`](evidence/t1_policy_scope-after.png)

**9. Bastion deployment succeeded after the policy was moved**

![Bastion deployment succeeded after the policy was moved](evidence/t1_after_bastion-deployed.png)

</details>

</details>

<details>
<summary><b>Issue 2: Ubuntu-VM could not reach the SQL private endpoint</b> [reproduced on purpose]</summary>


* <u>Ticket</u>: [GitHub Issue #2](https://github.com/IdrisStackhouse/azure-p1-secure-hub-spoke/issues/2)
* <u>Ticket Summary</u>: "The web server can't connect to the database, though both are running."
* <u>Symptom</u>: The connection from the Ubuntu-VM to the endpoint timed out. With the Web-to-Database peering deleted, I received the error:
    ```
    nc: connect to 10.2.0.4 port 1433 (tcp) timed out: Operation now in progress
    ```
* <u>Root Cause</u>: Both spokes were peered to the hub but not to each other. The hub has no gateway or firewall to forward traffic between them, and VNet peering is non-transitive, meaning traffic from one spoke can't pass through the hub to the other. The Web spoke had no route to 10.2.0.0/24. In this design, the spokes need direct peering.
* <u>Resolution</u>: Recreated `peer-web-to-database` and `peer-database-to-web`. Effective routes on the VM's NIC show 10.2.0.0/24 with the next hop type VNet peering, and `nc` succeeds again.
* <u>Lesson learned</u>: A timeout (silent drop) points to routing or filtering. "Connection refused" would point at the service.
* <u>Evidence</u>: Peering lists before and after, effective routes before and after, and the `nc` timeout and success.

<details>
<summary>Screenshots for Issue 2 (8)</summary>

**1. `Web_Spoke-Vnet` peerings before the spoke-to-spoke peering: only `peer-web-to-hub`**

![`Web_Spoke-Vnet` peerings before the spoke-to-spoke peering: only `peer-web-to-hub`](evidence/t2-web-to-hub_before.png)

**2. `Database_Spoke-Vnet` peerings before the spoke-to-spoke peering**

![`Database_Spoke-Vnet` peerings before the spoke-to-spoke peering](evidence/t2-database-to-hub_before.png)

**3. Effective routes on `ubuntu-vm25` with no route to 10.2.0.0/24**

![Effective routes on `ubuntu-vm25` with no route to 10.2.0.0/24](evidence/t2_effective_routes_broken.png)

**4. `nc -zv -w 5 10.2.0.4 1433` times out**

![`nc -zv -w 5 10.2.0.4 1433` times out](evidence/t2_broken_nc_timeout.png)

**5. `Web_Spoke-Vnet` peerings after: `peer-web-to-hub` and `peer-web-to-database`**

![`Web_Spoke-Vnet` peerings after: `peer-web-to-hub` and `peer-web-to-database`](evidence/t2-web_spoke_peerings_after.png)

**6. `Database_Spoke-Vnet` peerings after the spoke-to-spoke peering was recreated**

![`Database_Spoke-Vnet` peerings after the spoke-to-spoke peering was recreated](evidence/t2-database_peerings_after.png)

**7. Effective routes on `ubuntu-vm25` with 10.2.0.0/24 back, next hop VNet peering**

![Effective routes on `ubuntu-vm25` with 10.2.0.0/24 back, next hop VNet peering](evidence/t2_effective_routes_restored.png)

**8. `nc -zv -w 5 10.2.0.4 1433` succeeds again**

![`nc -zv -w 5 10.2.0.4 1433` succeeds again](evidence/t2_restored_nc-success.png)

</details>

</details>

<details>
<summary><b>Issue 3: SQL name resolved to a public address</b> [reproduced on purpose]</summary>


* <u>Ticket</u>: [GitHub Issue #3](https://github.com/IdrisStackhouse/azure-p1-secure-hub-spoke/issues/3)
* <u>Ticket Summary</u>: "The app is trying to reach the database over the public internet instead of the private network."
* <u>Symptom</u>: `nslookup` from the Ubuntu-VM followed the CNAME chain through `privatelink.database.windows.net` and `trafficmanager.net` and ended at 20.40.228.131, a public Microsoft address for Azure SQL, not my private endpoint. `nc` to 10.2.0.4 on 1433 succeeded in the same run, so the network path was fine.
* <u>Root Cause</u>: The Private DNS zone was linked *only* to `Database_Spoke-Vnet`, but the lookup runs from `Web_Spoke-Vnet`. Without a link, the Web spoke couldn't see the zone's A record, so the lookup fell through to public DNS and returned the Microsoft public address instead of 10.2.0.4.
* <u>Resolution</u>: Added a virtual network link (`link-web-spoke`) from the zone to `Web_Spoke-Vnet`, then ran `sudo resolvectl flush-caches`. `nslookup` now returns 10.2.0.4.
* <u>Lesson learned</u>: Routing worked and DNS didn't, so test each layer separately. DNS decides whether the private endpoint is actually used.
* <u>Evidence</u>: `nslookup` before and after, and the VNet links list showing both 'Completed.'

<details>
<summary>Screenshots for Issue 3 (4)</summary>

**1. Private DNS zone recordsets: `portfolio-sqlserver` A record**

![Private DNS zone recordsets: `portfolio-sqlserver` A record](evidence/t3_dns_a-record.png)

**2. `nslookup` before the fix ends at the public address 20.40.228.131**

![`nslookup` before the fix ends at the public address 20.40.228.131](evidence/t3_nslookup_before.png)

**3. Virtual network links: `link-database-spoke` and `link-web-spoke`, both Completed**

![Virtual network links: `link-database-spoke` and `link-web-spoke`, both Completed](evidence/t3-fix_capture.png)

**4. `nslookup` after the fix (caches flushed) returns 10.2.0.4**

![`nslookup` after the fix (caches flushed) returns 10.2.0.4](evidence/t3-fixed.png)

</details>

</details>

<details>
<summary><b>Issue 4: NSG deny rule had no effect on the private endpoint</b> [hit naturally while testing]</summary>

* <u>Ticket</u>: [GitHub Issue #4](https://github.com/IdrisStackhouse/azure-p1-secure-hub-spoke/issues/4)
* <u>Ticket Summary</u>: "A network block I configured is not stopping unauthorized traffic."
* <u>Symptom</u>: With the allow rule's source changed to 10.9.9.0/24 (so the Ubuntu-VM no longer matched) `nc -zv -w 5 10.2.0.4 1433` still succeeded.
* <u>Root Cause</u>: The Private Endpoint Network Policy on Database_Spoke-Subnet was disabled, so NSG rules were not applied to the traffic to the endpoint. 
* <u>Resolution</u>: Database_Spoke-Subnet → Private endpoint network policy: Disabled → Network security groups. The same test then timed out. I restored the source to 10.1.0.0/24 and nc succeeded again.
* <u>Lesson learned</u>: Verify a control by trying to break it. A passing test only means something if a failing test was possible.
* <u>Evidence</u>: Rules list with 10.9.9.0/24, the `nc` success before the fix, the subnet setting, the `nc` timeout after, and the restored rules and success.

<details>
<summary>Screenshots for Issue 4 (10)</summary>

**1. Baseline: `nc` from Ubuntu-VM to 10.2.0.4:1433 succeeds**

![Baseline: `nc` from Ubuntu-VM to 10.2.0.4:1433 succeeds](evidence/t4_positive_nc-success.png)

**2. `nsg-database-spoke` allow rule with its source changed to 10.9.9.0/24**

![`nsg-database-spoke` allow rule with its source changed to 10.9.9.0/24](evidence/t4_before_rules-10-9-9-0.png)

**3. `nc` still succeeds even though the allow rule no longer matches**

![`nc` still succeeds even though the allow rule no longer matches](evidence/t4_before_nc-still-succeeds.png)

**4. `Database_Spoke-Subnet`: private endpoint network policy is Disabled**

![`Database_Spoke-Subnet`: private endpoint network policy is Disabled](evidence/t4_before_policy-disabled.png)

**5. Changing the private endpoint network policy to Network security groups**

![Changing the private endpoint network policy to Network security groups](evidence/t4_fix_policy-nsg.png)

**6. Subnet saved with the new setting**

![Subnet saved with the new setting](evidence/t4_fix_saved.png)

**7. `nc` now times out**

![`nc` now times out](evidence/t4_after_nc-blocked.png)

**8. Allow rule restored to 10.1.0.0/24**

![Allow rule restored to 10.1.0.0/24](evidence/t4_restored_rules.png)

**9. Private endpoint network policy left at Network security groups**

![Private endpoint network policy left at Network security groups](evidence/t4_restored_policy-enabled.png)

**10. `nc` succeeds again with the restored rule**

![`nc` succeeds again with the restored rule](evidence/t4_restored_nc-success.png)

</details>

</details>

<b>Other things I ran into:</b>
* The VM size I planned (B1s) was not available because of a CPU quota, so I used Standard_D2als_v6 instead.
* The first VM deployment gave the NIC a public IP, which I disassociated. 
* The Bastion wizard defaulted to Premium SKU and a new VNet, so I changed it to Basic and Hub-Vnet before deploying.
* The policy wizard showed an expired access token error that looked like a configuration problem. Refreshing and signing in fixed it.
* The first audit run said "None found" for every check. I tested it against a deliberately bad NSG rule and it still found nothing, because the subscription-wide `az ... list` calls returned almost nothing. I rewrote the script to list each resource group separately, and it then caught the test rule. 

## 5. FinOps: Cost & Cleanup Strategy

Rates below are **effective rates from Cost Management** (billed cost divided by usage for that meter), not public list prices.

| Resource / Component | Billing Model & Effective Rate | FinOps Guardrail Applied | Observed cost (12/31) |
| :--- | :--- | :--- | :--- |
| **Budget (`AZ-104`)** | $15.00 per month, set at the billing-account scope | Cost alerts at 50%, 80%, 90% and 100%, plus a 110% forecast alert, set before any resource was created ([screenshot](evidence/finops_budget_alert-thresholds.png)). | $6.42 of $15.00 used |
| **Private endpoint** | $0.010 per hour while it exists (about $7.30 per month if left running) | Deleted with the resource group after testing. It keeps billing until then, even when the VM is off. | $2.85 (about 285 hours) |
| **Linux VM (Standard_D2als_v6)** | $0.080 per hour while running | Auto-shutdown enabled, 7:00 PM Eastern, with an email notice beforehand. Stopped between sessions. | $3.59 (about 45 hours) |
| **Managed disk (Standard SSD, E4)** | $2.40 per month, billed even while the VM is stopped | Deleted with the resource group. | $1.11 (disk and operations) |
| **Azure Bastion (Basic)** | $0.190 per hour while provisioned | Deployed for validation only and deleted right after. Deployed 12/18 (used), 12/20 (not needed) and 12/31 (final session). Each deployment took about 11 to 12 minutes ([screenshot](evidence/finops_bastion_deployments.png)). | $0.35 (about 1.8 hours) |
| **Bastion public IP (Standard, static)** | $0.005 per hour while the resource exists | Created 12/18 and deleted 12/20, about two days, so it outlived the first Bastion ([screenshot](evidence/finops_public-ip_activity-log.png)). | $0.24 (about 48 hours) |
| **VM public IP (`ubuntu-vm-ip`)** | $0.005 per hour while the resource exists | Created with the VM on 12/18 and deleted the same day, so the VM ended up with no public IP ([screenshot](evidence/finops_vm-public-ip_activity-log.png)). | $0.03 (a few hours) |
| **Private DNS zone** | $0.50 per month per zone, plus $0.40 per million queries | Deleted with the resource group. | $0.19 |
| **Azure SQL Database** | Free offer, $0 within limits | Overage billing disabled; auto-pauses at the free limit. | $0.00 (meters `1 vCore - Free` and `General Purpose Data Stored - Free`) |
| **Peering and other data transfer** | Per GB | Kept small by testing with `nc` and `nslookup` only. | Under $0.01 each |

**Final cost:** **$8.36** from 12/3/2026 to 1/1/2027, against the $15.00 monthly budget ([screenshot](evidence/finops_final-cost-by-resource.png)). $1.89 of that was billed on 1/1, the day I deleted everything ([screenshot](evidence/finops_jan-cost-by-resource.png)).

| Resource group | Cost |
| :--- | :--- |
| `rg-spokes` | $7.77 |
| `rg-hub` | $0.59 |

### What the bill showed

- **The private endpoint was the largest single cost** at $2.85, about 34% of the total and the bulk of the $3.12 Virtual Network line. It bills every hour until it is deleted, whether or not anything is using it.
- **Stopping the VM does not stop the bill.** Auto-shutdown deallocates the VM, which ends its compute charge, but the disk and the private endpoint keep billing. Only deleting the resource groups ends those.
- **The VM ran only about 45 hours in total** across the whole build, because it was stopped between sessions.
- **Bastion stayed cheap** at about 1.8 billed hours in total, because each session was short and it was deleted the same day.
- **The public IP billed far longer than Bastion did** (about 48 hours vs about 1.8 hours). The public IP was created on 12/18 and not deleted until 12/20, so it kept billing after the first Bastion was gone. A public IP bills on its own, even with no Bastion attached, so it has to be deleted along with Bastion.
- **SQL cost nothing.** The Cost Management meters show the free offer applied and nothing was billed.

### Cleanup

Deleted `rg-hub` and `rg-spokes` on 1/1/2027. `az group list` now shows only `NetworkWatcherRG`, which Azure creates automatically ([screenshot](evidence/cleanup_az-group-list.png)). A final check on 1/2/2027 shows `NetworkWatcherRG` as the only resource left in the subscription ([screenshot](evidence/cleanup_all-resources.png)).

<details>
<summary>FinOps screenshots (13)</summary>

**1. Cost by service and meter: private endpoint $2.60, VM $2.06, disk $1.01, Bastion $0.30**

![Cost by service and meter: private endpoint $2.60, VM $2.06, disk $1.01, Bastion $0.30](evidence/finops_cost-by-meter.png)

**2. Cost by service: SQL Database $0.00 on the free meters**

![Cost by service: SQL Database $0.00 on the free meters](evidence/finops_cost-by-service_sql-free.png)

**3. Accumulated cost against the $15 `AZ-104` budget**

![Accumulated cost against the $15 `AZ-104` budget](evidence/finops_cost-chart_budget.png)

**4. Budget `AZ-104` alert conditions: actual cost at 50%, 80%, 90% and 100%, forecast at 110%**

![Budget AZ-104 alert conditions: actual cost at 50%, 80%, 90% and 100%, forecast at 110%](evidence/finops_budget_alert-thresholds.png)

**5. Cost by resource group**

![Cost by resource group](evidence/finops_cost-by-resource-group.png)

**6. Ubuntu-VM auto-shutdown: enabled, 7:00 PM Eastern**

![Ubuntu-VM auto-shutdown: enabled, 7:00 PM Eastern](evidence/finops_vm_auto-shutdown.png)

**7. `rg-hub` deployments: Bastion deployed 12/18, 12/20 and 12/31, about 11 to 12 minutes each**

![`rg-hub` deployments: Bastion deployed 12/18, 12/20 and 12/31, about 11 to 12 minutes each](evidence/finops_bastion_deployments.png)

**8. `rg-hub` activity log: public IP created 12/18, deleted 12/20**

![`rg-hub` activity log: public IP created 12/18, deleted 12/20](evidence/finops_public-ip_activity-log.png)

**9. Cleanup: `az group list` shows only `NetworkWatcherRG`**

![Cleanup: az group list shows only NetworkWatcherRG](evidence/cleanup_az-group-list.png)

**10. Cleanup: All resources shows only `NetworkWatcher_eastus`**

![Cleanup: All resources shows only NetworkWatcher_eastus](evidence/cleanup_all-resources.png)

**11. Final cost by resource, 12/3/2026 to 1/1/2027: $8.36**

![Final cost by resource, 12/3/2026 to 1/1/2027: $8.36](evidence/finops_final-cost-by-resource.png)

**12. Cost on 1/1/2027, the day of deletion: $1.89**

![Cost on 1/1/2027, the day of deletion: $1.89](evidence/finops_jan-cost-by-resource.png)

**13. `ubuntu-vm-ip` activity log: VM public IP created and deleted on 12/18**

![ubuntu-vm-ip activity log: VM public IP created and deleted on 12/18](evidence/finops_vm-public-ip_activity-log.png)

</details>

## 6. Support Tooling
* <b>Network Watcher Evidence</b> used Next hop and IP flow verify to check routing and NSG decisions.
* <b>Run Commands:</b> used throughout for `nslookup` and `nc`.
* <b>Script:</b> `scripts/audit-network.ps1`.
* <b>Tickets:</b> issues 1 to 4 filed as GitHub issues using the ticket template.

<details>
<summary>Network Watcher and boot diagnostics (4 screenshots)</summary>

**1. Next hop from 10.1.0.4 to 10.2.0.4: `PrivateEndpoint`**

![Next hop from 10.1.0.4 to 10.2.0.4: `PrivateEndpoint`](evidence/support_next-hop_private-endpoint.png)

**2. IP flow verify, outbound to 10.2.0.4:1433: allowed by `AllowVnetOutBound`**

![IP flow verify, outbound to 10.2.0.4:1433: allowed by `AllowVnetOutBound`](evidence/support_ip-flow-verify_outbound-allowed.png)

**3. IP flow verify, inbound from 10.2.0.10 to port 22: denied by `deny-all-inbound` in `nsg-web-spoke`**

![IP flow verify, inbound from 10.2.0.10 to port 22: denied by `deny-all-inbound` in `nsg-web-spoke`](evidence/support_ip-flow-verify_inbound-denied.png)

**4. Marker line sent with Run Command, read back from the serial console log in Boot diagnostics**

![Marker line sent with Run Command, read back from the serial console log in Boot diagnostics](evidence/boot_diagnostics_serial-log-marker.png)

</details>

<details>
<summary>audit-network.ps1 output (2 screenshots)</summary>

**1. Test NSG `nsg-audit-test` with an allow-from-anywhere SSH rule: check 2 flags it, and check 3 lists untagged resources**

![Test NSG with an allow-from-anywhere SSH rule: check 2 flags it, and check 3 lists untagged resources](evidence/audit-script_bad-rule-detected.png)

**2. After deleting the test NSG: check 2 is clean again**

![After deleting the test NSG: check 2 is clean again](evidence/audit-script_after-cleanup.png)

</details>

## 7. What I'd Do Differently

To keep this lab focused on core networking, DNS, policy troubleshooting, and well within a $15 budget, I intentionally left out spoke-to-spoke inspection (Azure Firewall), automated Private DNS at scale, centralized logging, and Terraform (which I'm covering in a later project).

* <b>Spoke-to-spoke inspection</b>: The hub has no firewall or NVA (network virtual appliance), so traffic between spokes is not inspected or centrally controlled. Direct peering doesn't scale as spokes are added and is harder to manage. A better design would route through a hub firewall with route tables. 
* <b>Terraform</b>: This project was built in the portal, and I quickly realized how prone to errors that can be. A later project will rebuild this in Terraform to make the build repeatable and reviewable. 
* <b>Private DNS at scale</b>: Zones linked by hand would prove inefficient in an enterprise environment, and a missing link is exactly what went wrong in Issue 3. More spokes would call for a central DNS design managed by code.
* <b>Logging & monitoring</b>: I only used Network Watcher by hand. VNet flow logs or diagnostics were not used, so no traffic history was recorded.
