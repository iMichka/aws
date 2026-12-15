# Latest official Debian 13 (trixie) AMI, published by the Debian cloud team.
data "aws_ami" "debian13" {
  most_recent = true
  owners      = ["136693071363"] # Debian

  filter {
    name   = "name"
    values = ["debian-13-amd64-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_instance" "nat-instance-debian-13" {
  ami           = data.aws_ami.debian13.id
  instance_type = "t2.nano"

  network_interface {
    network_interface_id = aws_network_interface.nat-instance-debian-13-eni.id
    device_index         = 0
  }

  iam_instance_profile = aws_iam_instance_profile.nat-instance-debian-13-profile.name

  user_data = <<EOF
#!/bin/bash
sudo mkdir /tmp/ssm
cd /tmp/ssm
wget https://s3.amazonaws.com/ec2-downloads-windows/SSMAgent/latest/debian_amd64/amazon-ssm-agent.deb
sudo dpkg -i amazon-ssm-agent.deb
sudo systemctl enable amazon-ssm-agent
rm amazon-ssm-agent.deb

sudo apt-add-repository ppa:ansible/ansible
sudo apt update
sudo apt install -y ansible awscli

# Enable IP forwarding persistently
echo "net.ipv4.ip_forward = 1" | sudo tee /etc/sysctl.d/99-nat.conf
sudo sysctl --system

# NAT/masquerade egress traffic with nftables.
# Newer Debian images use predictable interface names (enX0, ens5...) instead of eth0,
# so detect the interface holding the default route.
sudo DEBIAN_FRONTEND=noninteractive apt install -y nftables
IFACE=$(ip -o -4 route show to default | awk '{print $5}' | head -n1)
cat <<NFT | sudo tee /etc/nftables.conf
#!/usr/sbin/nft -f
flush ruleset

table ip nat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "$IFACE" masquerade
  }
}
NFT
sudo systemctl enable nftables
sudo systemctl restart nftables
  EOF

  tags = {
    Name = "nat-instance-debian-13"
  }

}

resource "aws_network_interface" "nat-instance-debian-13-eni" {
  subnet_id         = aws_subnet.public-mastodon.id
  security_groups   = [aws_security_group.main-security-group.id]
  source_dest_check = false

  tags = {
    Name = "nat-instance-debian-13-eni"
  }
}

resource "aws_iam_instance_profile" "nat-instance-debian-13-profile" {
  name = "nat-instance-debian-13-profile"
  role = aws_iam_role.ec2-role.id
}

# Dedicated public IP so the new instance can reach the internet while the old one
# keeps mastodon-public-eip. The EIP can only be associated with one instance at a time.
resource "aws_eip" "nat-instance-debian-13-eip" {
  domain = "vpc"

  tags = {
    Name = "nat-instance-debian-13-eip"
  }
}

resource "aws_eip_association" "nat-instance-debian-13-eip-association" {
  instance_id   = aws_instance.nat-instance-debian-13.id
  allocation_id = aws_eip.nat-instance-debian-13-eip.id
}
