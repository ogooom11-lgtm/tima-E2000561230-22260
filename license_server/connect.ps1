# Run locally once for a dedicated FinAxis Telegram bot.
$ErrorActionPreference = 'Stop'
$base = (Read-Host 'Worker HTTPS origin').Trim().TrimEnd('/')
if ($base -notmatch '^https://finaxis-license-server\.[a-z0-9-]+\.workers\.dev$') {
    throw 'Check the production workers.dev URL.'
}
$health = Invoke-RestMethod -Uri "$base/health" -MaximumRedirection 0
if ($health.service -ne 'FinAxis' -or $health.version -ne 1) { throw 'Unexpected Worker response' }
function Read-FinAxisSecret([string]$Label) {
    $secure = Read-Host $Label -AsSecureString
    return [System.Net.NetworkCredential]::new('', $secure).Password
}
try {
    $bot = Read-FinAxisSecret 'TELEGRAM_BOT_TOKEN'
    $secret = Read-FinAxisSecret 'TELEGRAM_WEBHOOK_SECRET'
    if ($secret -cnotmatch '^[A-Za-z0-9_-]{1,256}$' -or $bot -notmatch '^[0-9]+:[a-zA-Z0-9_-]+$') {
        throw 'Format'
    }
    $api = "https://api.telegram.org/bot$bot"
    $url = "$base/telegram"
    $info = Invoke-RestMethod -Uri "$api/getWebhookInfo" -MaximumRedirection 0
    if ($info.result.url -and $info.result.url -ne $url) {
        Write-Warning 'Bot already has another webhook. No changes made.'
        return
    }
    $body = @{url=$url;secret_token=$secret;allowed_updates=@('message','callback_query')} | ConvertTo-Json
    $response = Invoke-RestMethod -Method Post -Uri "$api/setWebhook" -ContentType 'application/json' -Body $body -MaximumRedirection 0
    $info = Invoke-RestMethod -Uri "$api/getWebhookInfo" -MaximumRedirection 0
    if (!$response.ok -or $info.result.url -ne $url) { throw 'Webhook' }
    Write-Output 'Webhook registered. Send /check to the bot.'
} catch {
    Write-Warning 'Setup failed. Check token, webhook secret format and connectivity. Do not share error logs.'
} finally {
    Remove-Variable bot,secret,api,body -ErrorAction SilentlyContinue
}
