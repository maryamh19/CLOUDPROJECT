# CloudProject: Blue-Green CI/CD on AWS

**SET 472 Cloud Computing, Topic 15** · Egyptian Chinese University · Dr. Cherry Aly hhh

A Flask demo site deployed from GitHub to Amazon EC2. Each release starts in the inactive Docker slot, passes a health check, and then receives traffic through Nginx. A failed check after the switch restores the previous route.

- [Live HTTPS app](https://51.20.12.93/) — demo credentials are shared separately.
- [Public health endpoint](https://51.20.12.93/health)
- [GitHub Actions runs](https://github.com/maryamh19/CLOUDPROJECT/actions)
- [Observed automatic release](https://github.com/maryamh19/CLOUDPROJECT/actions/runs/47561079496)
- AWS Region: **Europe (Stockholm), eu-north-1**

## Architecture

```mermaid
flowchart LR
    G["GitHub Actions"] -->|"Test and push SHA tag"| E["Amazon ECR"]
    G -->|"Invoke deployment document"| S["AWS Systems Manager"]
    S --> H["EC2 deployment script"]
    E -->|"Pull image"| H
    H -->|"Check slot and reload"| N["Nginx"]
    U["Browser"] -->|"HTTPS and login"| N
    N --> B["Blue: Flask"]
    N --> D["Green: Flask"]
    U -->|"GET /release"| A["API Gateway"]
    A --> L["Lambda release details"]
    H --> M["CloudWatch"]
    L --> M
    M --> Q["SNS email"]
```

The two Flask slots share one EC2 instance. Nginx forwards requests to one slot at a time. The browser calls API Gateway separately to resolve the live release's commit and GitHub Actions run. Lambda scales this feature independently. Both slots being present does not provide instance failover.

## Run the Flask app locally

From the repository root:

```bash
docker build -t cloudproject:local .
docker run --rm -p 127.0.0.1:5000:5000 -e APP_VERSION=local cloudproject:local
```

Open http://127.0.0.1:5000/health in a browser. The production certificate, gateway login, and AWS deployment require the AWS environment below.

## Deploy on AWS

### 1. Provision and bootstrap EC2

1. Create an Ubuntu EC2 instance in `eu-north-1`, with an encrypted EBS root volume. Install Docker, Compose, AWS CLI, and SSM Agent. Attach an EC2 instance role with `AmazonSSMManagedInstanceCore` and read access to the `cloudproject` ECR repository.
2. Create a private ECR repository called `cloudproject`. Keep image encryption enabled. Grant the EC2 role `ecr:GetAuthorizationToken` and scope the image and layer download permissions to this repository.
3. Clone this repository to `/home/ubuntu/CLOUDPROJECT`. Start the baseline Compose services named `blue`, `green`, and `nginx`. Flask listens on container port 5000. The deployment script probes host ports 5001 and 5002, and Nginx serves the public traffic. Set the Nginx upstream `active_environment` to a valid initial slot, for example `server blue:5000;`. Give all three services a persistent restart policy.
4. Install the deployment script at `/usr/local/sbin/cloudproject-deploy`, owned by root and executable. It must accept a full 40-character Git commit SHA and an application version. Before enabling the workflow, verify that `curl -fsS http://127.0.0.1/health` returns healthy JSON and that the instance is online in Systems Manager.
5. Give Nginx a valid TLS certificate and a read-only password hash file stored outside Git. The demo uses a Let's Encrypt IP certificate. Configure webroot renewal, an Nginx reload hook, and verify renewal. Expose HTTPS 443 and the HTTP 80 redirect/ACME route. Retain administrative SSH access only as needed. Keep ports 5001 and 5002 out of public inbound rules.

### 2. Configure Systems Manager and GitHub Actions

Create a **Command** document called `CloudProjectDeploy` (schema 2.2) in the same region. Use parameters `CommitSha` and `AppVersion` with `interpolationType: ENV_VAR`, validate their formats, and pass them to the installed script in one `aws:runShellScript` step:

```yaml
schemaVersion: '2.2'
description: Deploy a CloudProject image to the inactive slot
parameters:
  CommitSha:
    type: String
    allowedPattern: '^[0-9a-f]{40}$'
    interpolationType: ENV_VAR
  AppVersion:
    type: String
    allowedPattern: '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'
    interpolationType: ENV_VAR
mainSteps:
  - action: aws:runShellScript
    name: deploy
    inputs:
      timeoutSeconds: '300'
      runCommand:
        - 'exec /usr/local/sbin/cloudproject-deploy "$SSM_CommitSha" "$SSM_AppVersion"'
```

Use an SSM Agent that supports environment-variable interpolation. Point the workflow at the command document version actually deployed.

| GitHub setting | Value |
| --- | --- |
| Repository variable `AWS_REGION` | `eu-north-1` |
| Repository variable `AWS_ACCOUNT_ID` | Your AWS account ID |
| Repository variable `ECR_REPOSITORY` | `cloudproject` |
| Actions secret `AWS_ACCESS_KEY_ID` | Access key ID for the scoped CI identity |
| Actions secret `AWS_SECRET_ACCESS_KEY` | Matching secret access key |
| Deploy job `INSTANCE_ID` | Your EC2 instance ID |

The CI identity needs registry authorization, scoped ECR upload permissions (including `ecr:BatchGetImage`), and `ssm:SendCommand` scoped to the specific document and EC2 instance. Give it `ssm:GetCommandInvocation` to read the deployment result and restrict the request region. Do not use EC2's instance role for GitHub credentials. Never commit credentials, TLS keys, the password-hash file, or a credential export.

### 3. Configure release details and monitoring

1. Create the Python Lambda function `cloudproject-release-details` and attach it to the HTTP API route `GET /release`. The handler validates the release string `release-<12 hex>-<run ID>-<attempt>` and returns the commit, run URL, and attempt. Deploy the function and use the API's `$default` stage with auto-deploy.
2. Allow the public website's HTTPS origin and the GET method in API Gateway CORS. Update the frontend's API endpoint for the new environment. Once shipped, click **View deployment run** on the authenticated home page.
3. Create the `CloudProject` CloudWatch dashboard with CPU, incoming/outgoing network traffic and an alarm status widget. Configure the `CloudProject-CPU` alarm and a confirmed SNS email subscription. Verify email delivery using a simulated alarm state change.
4. Save the host deployment script and Lambda source in the project repository if they are still only on EC2 or in the AWS console. The CI pipeline deploys the EC2 application. Provisioning and changes to supporting AWS resources are separate steps.

## Normal release and rollback

Push to `main` and watch **test → publish → deploy**. A pull request runs tests. A passing main commit is pushed to ECR with its full SHA and deployed through SSM. The host script locks the deployment, checks the live slot, pulls the image, starts the inactive service, and checks its reported version before gracefully reloading Nginx. It then checks the public-facing proxy path. If that final check fails, the script restores the old route and waits until the previous version is healthy again. A successful restoration still reports the candidate deployment as failed.

## Demo evidence

| Check | Observed result |
| --- | --- |
| Automated release | All three GitHub jobs passed. |
| Public release switch | HTTP 200 at 21:43:08 Cairo time on the old version and at 21:43:09 on the new version. All sampled requests shown through the switch returned 200. |
| Rollback | Simulated failure after switching to a healthy demo candidate. The same original version appeared before and after the rollback. |
| Authentication | HTTPS home page returned 401 without credentials and 200 with correct credentials. |
| Serverless scaling | Lambda reached 10 concurrent executions at 21:00 UTC. The visible function error chart showed zero. |
| Monitoring | The team received a real SNS email from a deliberately triggered CloudWatch alarm. |

The release probe is evidence of continuity at its sampling rate. The Lambda graph measures the serverless feature, rather than the capacity of the EC2 host.

## Troubleshooting and cleanup

- **ECR push returns 403:** Check that the publishing identity has the repository's image read and layer-upload actions.
- **SSM command cannot target EC2:** Check Fleet Manager in the correct region, the EC2 instance profile, and its connectivity to SSM.
- **App is unavailable after a reboot:** Inspect `docker ps -a`, start both Flask slots before Nginx if necessary, and check health locally before checking the public URL.
- **TLS or login fails:** Test the HTTPS URL explicitly. Check the published port, certificate renewal, and whether the Nginx HTTPS home route requires authentication.
- Before grading, verify billing notifications and certificate renewal. After grading, remove the project resources and recovery copies as agreed with the account owner and revoke the project CI key when it is no longer needed.
