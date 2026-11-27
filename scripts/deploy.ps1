
param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("blue", "green")]
    [string]$Target
)

$ErrorActionPreference = "Stop"

if ($Target -eq "blue") {
    $Port = 5001
}
else {
    $Port = 5002
}

Write-Host "Checking $Target environment..."

try {
    $Health = Invoke-RestMethod "http://localhost:$Port/health" -TimeoutSec 5

    if ($Health.status -ne "healthy") {
        throw "Environment is not healthy"
    }

    Write-Host "Health check passed!"
}
catch {
    Write-Host "Deployment rejected. Previous environment remains active."
    exit 1
}

Write-Host "Switching Nginx traffic to $Target..."

$config = @"
upstream active_environment {
    server ${Target}:5000;
}

server {
    listen 80;

    location / {
        proxy_pass http://active_environment;
        proxy_set_header Host `$host;
        proxy_set_header X-Real-IP `$remote_addr;
    }
}
"@

Set-Content -Path "nginx/default.conf" -Value $config

docker exec nginx nginx -t

if ($LASTEXITCODE -ne 0) {
    Write-Host "Invalid Nginx configuration. Deployment stopped."
    exit 1
}

docker exec nginx nginx -s reload

if ($LASTEXITCODE -ne 0) {
    Write-Host "Nginx reload failed."
    exit 1
}

Write-Host "Deployment successful! Active environment: $Target"
