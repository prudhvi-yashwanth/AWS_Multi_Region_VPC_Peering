######################################
# Data source to fetch the latest Amazon Linux 2023 AMI
######################################

data "aws_ami" "amazon_linux" {
  most_recent = true

  owners = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

#####################################
# Security group for EC2 instances
#####################################
resource "aws_security_group" "this" {
  name   = "${var.name}-sg"
  vpc_id = var.vpc_id

  ingress {
  description = "Allow ICMP (ping)"
  from_port   = -1
  to_port     = -1
  protocol    = "icmp"
  cidr_blocks = [
    "10.0.0.0/16",
    "10.1.0.0/16",
    "10.2.0.0/16"
  ]
}

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

#####################################
# IAM Role and Instance Profile for SSM
#####################################

resource "aws_iam_role" "ssm_role" {
  name = "${var.name}-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_attach" {
  role       = aws_iam_role.ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "this" {
  name = "${var.name}-instance-profile"
  role = aws_iam_role.ssm_role.name
}

#####################################
# EC2 Instance
#####################################
resource "aws_instance" "this" {
  ami = data.aws_ami.amazon_linux.id
  instance_type = "t3.micro"
  source_dest_check = false
  subnet_id = var.subnet_id

  vpc_security_group_ids = [aws_security_group.this.id]

  iam_instance_profile = aws_iam_instance_profile.this.name

  associate_public_ip_address = false

  tags = {
    Name = var.name
  }
}



