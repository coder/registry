---
display_name: AWS EC2 (Linux)
description: Provision AWS EC2 VMs as Coder workspaces
icon: ../../../../.icons/aws.svg
verified: true
tags: [vm, linux, aws, persistent-vm]
---

# AWS EC2 (Linux)

Run each workspace on its own Linux EC2 instance. Developers pick the region and the instance type. When a workspace stops, Coder stops the instance instead of deleting it, so the whole disk is there on the next start.

![A running AWS EC2 Linux workspace in Coder: region us-east-2, instance type t3.large, an 8 GiB disk, and the code-server, Terminal, and VS Code Desktop apps on the dev agent](../../.images/aws-linux-workspace.png)

![code-server running in the workspace, with a terminal showing the AWS Linux kernel, 2 CPUs, 7.7 GiB of memory, the root disk, and passwordless sudo](../../.images/aws-linux-terminal.png)

## Why this template

Each workspace is a persistent Linux machine. Stop and start keep the whole disk, not only the home directory, so it works like a laptop that is always there: tools a developer installs stay installed, and build caches, `node_modules`, and Docker images stay warm. The rest builds on that:

- **A full VM per workspace:** each workspace has its own kernel, disk, and `sudo`. Developers can install Docker, system services, and anything else a normal Linux machine runs.
- **No secrets on the instance:** the agent uses `aws-instance-identity` auth, and the instance gets no IAM role, so it holds no AWS credentials and no Coder token.
- **A small policy:** the provisioner can change or terminate only instances with the `Coder_Provisioned = true` tag.

## VM or container

Containers are usually better for working on a single service. A VM is better for:

- **Multi-service monorepos.** Developers can run the whole stack on one machine, with Docker Compose, databases, and queues, as they would on a laptop.
- **Kernel and system work.** Each workspace has its own kernel, so developers can load kernel modules, change system settings, and reboot.

For more on the tradeoffs, see [Four reference architectures for CDEs: Kubernetes vs. VMs](https://coder.com/blog/four-reference-architectures-for-cdes-kubernetes-vs-vms).

## When to use another template

This template gives each developer a long-lived VM. Other templates fit other work better:

- **Ephemeral EC2:** a [VM that does not keep its disk](https://github.com/bpmct/coder-templates/tree/main/aws-linux-ephemeral), for a clean machine on every start and no EBS cost while stopped.
- **Kubernetes:** work on a single service, and short-lived environments. Pods start faster and pack densely on shared nodes, but share the node kernel.
- **[Sandbox templates](https://registry.coder.com/templates?search=tag:sandbox):** AI agents that start a new workspace for each task. They start in seconds and block the network by default.
- **AWS EC2 (Windows):** Windows development.

## Customize

This template is a starting point. Most teams change these:

- **The AMI, for the whole team.** Bake languages, Docker, system packages, or a custom kernel into your own AMI, for example with Packer, and change `owners` and the name filter in `data.aws_ami.ubuntu`. Most `amd64` Linux AMIs with cloud-init and systemd work. The default is the newest Ubuntu 20.04 AMI from Canonical, which is past the end of standard support. New workspaces get the newest matching AMI; existing ones keep theirs (`ignore_changes = [ami]`).
- **Modules, for tools and apps.** Add [registry modules](https://registry.coder.com/modules) to `main.tf`: for example `git-clone` to clone a repository on create, `claude-code` or `cursor` for AI tools, or `devcontainers-cli` to run dev containers on the VM. The template already uses `code-server`, `jetbrains`, `aws-region`, and `aws-ec2-instance-type`.
- **Scripts, for team setup.** Put commands in the agent's `startup_script`, or add `coder_script` resources that run on start or stop, for example to install a tool or start a service.
- **Personalization, for each developer.** Add the `dotfiles` module so each developer applies their own dotfiles repository, or the `personalize` module, which runs a `~/personalize` script that the developer owns. Because the disk persists, what they install stays.
- **Instance size and disk, for real work.** The defaults (t3 sizes up to `t3.2xlarge`, default `t3.micro`, and the AMI's small root disk) are too small for most teams, so change them too. Use the `include` input of `aws-ec2-instance-type` to offer larger instance families, set a bigger default, and add a `root_block_device` block to set the disk size.

## Prerequisites

- **AWS credentials for the Coder provisioner.** An IAM role on the Coder host is best, because it stores no keys. Environment variables such as `AWS_ACCESS_KEY_ID` or a [shared credentials file](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-files.html) at `~/.aws/credentials` also work. See the AWS provider's [authentication methods](https://registry.terraform.io/providers/hashicorp/aws/latest/docs#authentication-and-configuration).
- **The IAM policy** in [Permissions](#permissions), attached to those credentials.
- **A default VPC** in each region developers pick, or your own subnet (see [Network](#network)).
- **A route from the instance to the Coder access URL.** The agent dials out to it.

## Quick start

1. Give the Coder server AWS credentials, and attach the policy from [Permissions](#permissions).
2. Push the template:

   ```sh
   git clone https://github.com/coder/registry.git
   cd registry/registry/coder/templates/aws-linux
   coder templates push aws-linux -d .
   ```

3. Create a workspace from the dashboard, or with `coder create --template aws-linux my-workspace`.

## Workspace choices

The template has no variables to set at push. To change a default, edit `main.tf`. Developers pick the region and the instance type when they create a workspace, and cannot change them later. They can add or remove JetBrains IDEs at any time.

## Architecture

- **Instance:** one EC2 instance per workspace, tagged `Coder_Provisioned = true`. Start and stop change its power state. Delete terminates it.
- **Boot:** cloud-init creates the `coder` user with passwordless sudo and runs the Coder agent as a systemd service.
- **Agent:** signs in with the EC2 instance identity document.
- **Apps:** code-server, and the JetBrains IDEs the developer picked.

## Permissions

The Coder provisioner needs this policy. The first statement lets it launch instances and read EC2 state. The second lets it start, stop, change, and terminate only instances with the `Coder_Provisioned = true` tag, which the template sets. If you remove that tag from `main.tf`, start, stop, and delete fail.

<details>
<summary>IAM policy</summary>

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "VisualEditor0",
      "Effect": "Allow",
      "Action": [
        "ec2:GetDefaultCreditSpecification",
        "ec2:DescribeIamInstanceProfileAssociations",
        "ec2:DescribeTags",
        "ec2:DescribeInstances",
        "ec2:DescribeInstanceTypes",
        "ec2:DescribeInstanceStatus",
        "ec2:CreateTags",
        "ec2:RunInstances",
        "ec2:DescribeInstanceCreditSpecifications",
        "ec2:DescribeImages",
        "ec2:ModifyDefaultCreditSpecification",
        "ec2:DescribeVolumes"
      ],
      "Resource": "*"
    },
    {
      "Sid": "CoderResources",
      "Effect": "Allow",
      "Action": [
        "ec2:DescribeInstanceAttribute",
        "ec2:UnmonitorInstances",
        "ec2:TerminateInstances",
        "ec2:StartInstances",
        "ec2:StopInstances",
        "ec2:DeleteTags",
        "ec2:MonitorInstances",
        "ec2:CreateTags",
        "ec2:RunInstances",
        "ec2:ModifyInstanceAttribute",
        "ec2:ModifyInstanceCreditSpecification"
      ],
      "Resource": "arn:aws:ec2:*:*:instance/*",
      "Condition": {
        "StringEquals": {
          "aws:ResourceTag/Coder_Provisioned": "true"
        }
      }
    }
  ]
}
```

</details>

The policy has no IAM actions, because the template gives the instance no role.

## Network

This template applies no network rules. Each instance goes in a default subnet of the default VPC, with the VPC's default security group. That group allows all outbound traffic, and allows inbound traffic from other members of the group, so workspaces in one region can reach each other.

The workspace needs no inbound port. The agent dials out to the Coder server, so the web terminal, IDEs, and SSH all work through Coder. To limit the network:

- **Use your own security group.** Allow no inbound traffic, and allow outbound traffic only to the Coder server and the hosts you need. Set `vpc_security_group_ids` on `aws_instance.dev`.
- **Use a private subnet.** Set `subnet_id` to a subnet with no internet gateway or NAT that can still route to Coder.
- **Use a proxy or mirrors** for package registries, instead of IP ranges.
- **Keep the metadata service** at `169.254.169.254`. The agent signs in with it. Require IMDSv2 with `metadata_options` to limit it.

For the hosts that Coder, templates, and workspaces contact, and how to run with no internet at all, see [Air-gapped deployments](https://coder.com/docs/install/airgap).

## Limits

You can change or work around most of these by editing the Terraform in `main.tf`.

- The `coder` user has passwordless sudo, so anyone in the workspace is root on the VM.
- Region and instance type cannot change after create.
- `amd64` only. The zone is always `<region>a`, so the build fails if the instance type is not offered there.
- A stopped workspace still pays for its EBS volume.
