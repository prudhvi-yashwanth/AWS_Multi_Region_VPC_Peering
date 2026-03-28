# ---------------------------------------------------------------------------------------------------------------------
# 1. VPCs (with explicit Availability Zones)
#    Creates three VPCs in different regions, each with one private subnet.
#    DNS support and hostnames are enabled for SSM endpoints.
# ---------------------------------------------------------------------------------------------------------------------
module "vpc_us" {
  source = "./modules/vpc"
  providers = { aws = aws.us }

  cidr_block         = "10.0.0.0/16"
  subnet_cidr        = "10.0.1.0/24"
  name               = "vpc-us"
  availability_zone  = "us-east-1a"   # Choose an AZ that supports t3.micro
}

module "vpc_uk" {
  source = "./modules/vpc"
  providers = { aws = aws.uk }

  cidr_block         = "10.1.0.0/16"
  subnet_cidr        = "10.1.1.0/24"
  name               = "vpc-uk"
  availability_zone  = "eu-west-2a"
}

module "vpc_india" {
  source = "./modules/vpc"
  providers = { aws = aws.india }

  cidr_block         = "10.2.0.0/16"
  subnet_cidr        = "10.2.1.0/24"
  name               = "vpc-india"
  availability_zone  = "ap-south-1a"
}

# ---------------------------------------------------------------------------------------------------------------------
# 2. EC2 Instances
#    Launches one EC2 instance per region in the private subnet.
#    Each instance has an IAM role for SSM and a security group allowing ICMP.
# ---------------------------------------------------------------------------------------------------------------------
module "ec2_us" {
  source = "./modules/ec2"
  providers = { aws = aws.us }

  subnet_id = module.vpc_us.subnet_id
  vpc_id    = module.vpc_us.vpc_id
  name      = "ec2-us"
}

module "ec2_uk" {
  source = "./modules/ec2"
  providers = { aws = aws.uk }

  subnet_id = module.vpc_uk.subnet_id
  vpc_id    = module.vpc_uk.vpc_id
  name      = "ec2-uk"
}

module "ec2_india" {
  source = "./modules/ec2"
  providers = { aws = aws.india }

  subnet_id = module.vpc_india.subnet_id
  vpc_id    = module.vpc_india.vpc_id
  name      = "ec2-india"
}

# ---------------------------------------------------------------------------------------------------------------------
# 3. SSM VPC Endpoints
#    Creates interface endpoints for SSM, EC2Messages, and SSMMessages in each VPC.
#    Private DNS is enabled so the instance can reach the services via their standard hostnames.
# ---------------------------------------------------------------------------------------------------------------------
module "ssm_us" {
  source = "./modules/vpc_endpoints"
  providers = { aws = aws.us }

  vpc_id    = module.vpc_us.vpc_id
  subnet_id = module.vpc_us.subnet_id
  region    = "us-east-1"
}

module "ssm_uk" {
  source = "./modules/vpc_endpoints"
  providers = { aws = aws.uk }

  vpc_id    = module.vpc_uk.vpc_id
  subnet_id = module.vpc_uk.subnet_id
  region    = "eu-west-2"
}

module "ssm_india" {
  source = "./modules/vpc_endpoints"
  providers = { aws = aws.india }

  vpc_id    = module.vpc_india.vpc_id
  subnet_id = module.vpc_india.subnet_id
  region    = "ap-south-1"
}

# ---------------------------------------------------------------------------------------------------------------------
# 4. Transit Gateways (TGWs)
#    Creates a TGW per region with default route table association/propagation disabled.
#    This gives us full control over routing.
# ---------------------------------------------------------------------------------------------------------------------
module "tgw_us" {
  source = "./modules/tgw"
  providers = { aws = aws.us }
  name = "tgw-us"
}

module "tgw_uk" {
  source = "./modules/tgw"
  providers = { aws = aws.uk }
  name = "tgw-uk"
}

module "tgw_india" {
  source = "./modules/tgw"
  providers = { aws = aws.india }
  name = "tgw-india"
}

# ---------------------------------------------------------------------------------------------------------------------
# 5. VPC Attachments to TGWs
#    Attaches each VPC to its regional TGW using the private subnet.
#    This creates a network link between the VPC and the TGW.
# ---------------------------------------------------------------------------------------------------------------------
module "attach_us" {
  source = "./modules/tgw_attachment"
  providers = { aws = aws.us }

  tgw_id    = module.tgw_us.tgw_id
  vpc_id    = module.vpc_us.vpc_id
  subnet_id = module.vpc_us.subnet_id
  name      = "attach-us"
}

module "attach_uk" {
  source = "./modules/tgw_attachment"
  providers = { aws = aws.uk }

  tgw_id    = module.tgw_uk.tgw_id
  vpc_id    = module.vpc_uk.vpc_id
  subnet_id = module.vpc_uk.subnet_id
  name      = "attach-uk"
}

module "attach_india" {
  source = "./modules/tgw_attachment"
  providers = { aws = aws.india }

  tgw_id    = module.tgw_india.tgw_id
  vpc_id    = module.vpc_india.vpc_id
  subnet_id = module.vpc_india.subnet_id
  name      = "attach-india"
}

# ---------------------------------------------------------------------------------------------------------------------
# 6. TGW Peering (Requests)
#    Creates cross‑region peering attachments from the US TGW to UK and India.
#    The attachments start in "pendingAcceptance" state.
# ---------------------------------------------------------------------------------------------------------------------
module "tgw_peering_us_uk" {
  source = "./modules/tgw_peering"
  providers = { aws = aws.us }

  tgw_id      = module.tgw_us.tgw_id
  peer_tgw_id = module.tgw_uk.tgw_id
  peer_region = "eu-west-2"
  name        = "us-uk"
}

module "tgw_peering_us_india" {
  source = "./modules/tgw_peering"
  providers = { aws = aws.us }

  tgw_id      = module.tgw_us.tgw_id
  peer_tgw_id = module.tgw_india.tgw_id
  peer_region = "ap-south-1"
  name        = "us-india"
}

# ---------------------------------------------------------------------------------------------------------------------
# 7. Accept Peering Requests
#    Accepts the peering requests in the peer regions using the correct provider.
#    After acceptance, the peering becomes "available".
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_ec2_transit_gateway_peering_attachment_accepter" "us_uk_accept" {
  provider = aws.uk
  transit_gateway_attachment_id = module.tgw_peering_us_uk.peering_id
}

resource "aws_ec2_transit_gateway_peering_attachment_accepter" "us_india_accept" {
  provider = aws.india
  transit_gateway_attachment_id = module.tgw_peering_us_india.peering_id
}

# ---------------------------------------------------------------------------------------------------------------------
# 8. Wait for Attachments to Become Available
#    All VPC attachments and peering acceptors must be fully ready before we add routes.
#    This sleep prevents "IncorrectState" errors.
# ---------------------------------------------------------------------------------------------------------------------
resource "time_sleep" "wait_for_tgw_attachments" {
  depends_on = [
    module.attach_us,
    module.attach_uk,
    module.attach_india,
    aws_ec2_transit_gateway_peering_attachment_accepter.us_uk_accept,
    aws_ec2_transit_gateway_peering_attachment_accepter.us_india_accept,
  ]
  create_duration = "30s"
}

# ---------------------------------------------------------------------------------------------------------------------
# 9. VPC Route Tables – Add Routes to Remote VPCs via Local TGW
#    These routes tell the VPC to send traffic for other VPC CIDRs to the Transit Gateway.
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_route" "us_to_uk" {
  provider = aws.us
  route_table_id = module.vpc_us.route_table_id
  destination_cidr_block = "10.1.0.0/16"
  transit_gateway_id = module.tgw_us.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_route" "us_to_india" {
  provider = aws.us
  route_table_id = module.vpc_us.route_table_id
  destination_cidr_block = "10.2.0.0/16"
  transit_gateway_id = module.tgw_us.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_route" "uk_to_us" {
  provider = aws.uk
  route_table_id = module.vpc_uk.route_table_id
  destination_cidr_block = "10.0.0.0/16"
  transit_gateway_id = module.tgw_uk.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_route" "india_to_us" {
  provider = aws.india
  route_table_id = module.vpc_india.route_table_id
  destination_cidr_block = "10.0.0.0/16"
  transit_gateway_id = module.tgw_india.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# Additional routes to enable UK ↔ India communication via the US hub
resource "aws_route" "uk_to_india" {
  provider = aws.uk
  route_table_id = module.vpc_uk.route_table_id
  destination_cidr_block = "10.2.0.0/16"
  transit_gateway_id = module.tgw_uk.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_route" "india_to_uk" {
  provider = aws.india
  route_table_id = module.vpc_india.route_table_id
  destination_cidr_block = "10.1.0.0/16"
  transit_gateway_id = module.tgw_india.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# ---------------------------------------------------------------------------------------------------------------------
# 10. TGW Custom Route Tables
#     We create one custom route table per TGW (instead of using the default) for fine‑grained control.
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_ec2_transit_gateway_route_table" "us_rt" {
  provider = aws.us
  transit_gateway_id = module.tgw_us.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table" "uk_rt" {
  provider = aws.uk
  transit_gateway_id = module.tgw_uk.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table" "india_rt" {
  provider = aws.india
  transit_gateway_id = module.tgw_india.tgw_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# ---------------------------------------------------------------------------------------------------------------------
# 11. TGW Static Routes
#     These routes tell the TGW how to reach remote VPCs via the peering attachments.
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_ec2_transit_gateway_route" "us_to_uk" {
  provider = aws.us
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.us_rt.id
  destination_cidr_block = "10.1.0.0/16"
  transit_gateway_attachment_id = module.tgw_peering_us_uk.peering_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route" "us_to_india" {
  provider = aws.us
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.us_rt.id
  destination_cidr_block = "10.2.0.0/16"
  transit_gateway_attachment_id = module.tgw_peering_us_india.peering_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route" "uk_to_us" {
  provider = aws.uk
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.uk_rt.id
  destination_cidr_block = "10.0.0.0/16"
  transit_gateway_attachment_id = module.tgw_peering_us_uk.peering_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route" "india_to_us" {
  provider = aws.india
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.india_rt.id
  destination_cidr_block = "10.0.0.0/16"
  transit_gateway_attachment_id = module.tgw_peering_us_india.peering_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# Routes for UK ↔ India via the US hub (transit through US TGW)
resource "aws_ec2_transit_gateway_route" "uk_to_india_via_us" {
  provider = aws.uk
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.uk_rt.id
  destination_cidr_block = "10.2.0.0/16"
  transit_gateway_attachment_id = module.tgw_peering_us_uk.peering_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route" "india_to_uk_via_us" {
  provider = aws.india
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.india_rt.id
  destination_cidr_block = "10.1.0.0/16"
  transit_gateway_attachment_id = module.tgw_peering_us_india.peering_id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# ---------------------------------------------------------------------------------------------------------------------
# 12. TGW Route Table Associations (VPC attachments)
#     Each VPC attachment must be associated with the TGW’s route table so that packets from the VPC use that table.
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_ec2_transit_gateway_route_table_association" "us_assoc" {
  provider = aws.us
  transit_gateway_attachment_id = module.attach_us.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.us_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_association" "uk_assoc" {
  provider = aws.uk
  transit_gateway_attachment_id = module.attach_uk.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.uk_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_association" "india_assoc" {
  provider = aws.india
  transit_gateway_attachment_id = module.attach_india.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.india_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# ---------------------------------------------------------------------------------------------------------------------
# 13. TGW Route Table Propagations (Optional)
#     Propagations allow routes from VPC attachments to be automatically added to the TGW route table.
#     We include them for completeness, but they are not strictly required because we use static routes.
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_ec2_transit_gateway_route_table_propagation" "us_prop" {
  provider = aws.us
  transit_gateway_attachment_id  = module.attach_us.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.us_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_propagation" "uk_prop" {
  provider = aws.uk
  transit_gateway_attachment_id  = module.attach_uk.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.uk_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_propagation" "india_prop" {
  provider = aws.india
  transit_gateway_attachment_id  = module.attach_india.attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.india_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

# ---------------------------------------------------------------------------------------------------------------------
# 14. TGW Route Table Associations (Peering attachments)
#     These are crucial – they allow packets that arrive via a peering attachment to be routed using the TGW route table.
#     Without these, traffic from the peered TGW would be dropped.
# ---------------------------------------------------------------------------------------------------------------------
resource "aws_ec2_transit_gateway_route_table_association" "us_peering_uk" {
  provider = aws.us
  transit_gateway_attachment_id  = module.tgw_peering_us_uk.peering_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.us_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_association" "uk_peering_us" {
  provider = aws.uk
  transit_gateway_attachment_id  = module.tgw_peering_us_uk.peering_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.uk_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_association" "us_peering_india" {
  provider = aws.us
  transit_gateway_attachment_id  = module.tgw_peering_us_india.peering_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.us_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}

resource "aws_ec2_transit_gateway_route_table_association" "india_peering_us" {
  provider = aws.india
  transit_gateway_attachment_id  = module.tgw_peering_us_india.peering_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.india_rt.id
  depends_on = [time_sleep.wait_for_tgw_attachments]
}