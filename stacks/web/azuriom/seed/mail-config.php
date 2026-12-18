#!/usr/bin/env php
<?php
/**
 * Synchronise les réglages mail d'Azuriom depuis les variables du .env.
 * Seules les clés mail.* sont modifiées ; le reste des settings n'est pas touché.
 */

declare(strict_types=1);

function fail(string $message): void
{
    fwrite(STDERR, "Erreur : {$message}\n");
    exit(1);
}

function envValue(string $name): ?string
{
    $value = getenv($name);

    if ($value === false) {
        return null;
    }

    return $value;
}

function appKey(): string
{
    $appKey = null;
    $configFile = (envValue('AZURIOM_CONFIG_DIR') ?: '/var/www/config').'/.env';

    if (is_file($configFile)) {
        foreach (file($configFile, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [] as $line) {
            if (str_starts_with($line, 'APP_KEY=')) {
                // « APP_KEY= » occupe 8 caractères : substr() garde la valeur
                // qui suit, trim() retire les espaces et guillemets du .env.
                $appKey = trim(substr($line, 8), " \t\n\r\0\x0B\"'");
                break;
            }
        }
    }

    // ??= n'affecte la valeur que si $appKey est encore null : la clé du
    // fichier .env est prioritaire, la variable d'environnement sert de repli.
    $appKey ??= trim(envValue('APP_KEY') ?? '', " \t\n\r\0\x0B\"'");

    if ($appKey === '') {
        fail('APP_KEY introuvable pour chiffrer le mot de passe SMTP.');
    }

    return $appKey;
}

function settingsEncrypter(): Illuminate\Encryption\Encrypter
{
    static $encrypter = null;

    if ($encrypter !== null) {
        return $encrypter;
    }

    $webroot = envValue('AZURIOM_WEBROOT') ?: '/var/www/html';
    $autoload = $webroot.'/vendor/autoload.php';

    if (! is_file($autoload)) {
        fail("autoload introuvable : {$autoload}");
    }

    require_once $autoload;

    $key = appKey();
    $key = str_starts_with($key, 'base64:')
        ? base64_decode(substr($key, 7), true)
        : $key;

    if ($key === false || strlen($key) !== 32) {
        fail('APP_KEY invalide : une clé de 32 octets est requise.');
    }

    $encrypter = new Illuminate\Encryption\Encrypter($key, 'AES-256-CBC');

    return $encrypter;
}

$mailEnabledRaw = envValue('AZURIOM_MAIL_ENABLED');
if ($mailEnabledRaw === null) {
    $mailEnabledRaw = 'true';
}
$mailEnabled = strtolower($mailEnabledRaw);

if ($mailEnabled === 'false' || $mailEnabled === '0') {
    $mailer = 'log';
} else {
    $mailer = envValue('MAIL_MAILER');
    if ($mailer === null || $mailer === '') {
        $mailer = 'smtp';
    }
}

$overrides = [
    'mail.mailer' => $mailer,
    'mail.from.address' => envValue('MAIL_FROM_ADDRESS'),
    'mail.smtp.host' => envValue('MAIL_HOST'),
    'mail.smtp.port' => envValue('MAIL_PORT'),
    'mail.smtp.username' => envValue('MAIL_USERNAME'),
];

// Le modèle Setting d'Azuriom chiffre mail.smtp.password avec APP_KEY.
$mailPassword = envValue('MAIL_PASSWORD');
if ($mailPassword !== null && $mailPassword !== '') {
    $overrides['mail.smtp.password'] = settingsEncrypter()->encrypt($mailPassword, false);
}

$encryptionRaw = envValue('MAIL_ENCRYPTION');
if ($encryptionRaw === null) {
    $encryptionRaw = '';
}
$encryption = strtolower($encryptionRaw);

if ($encryption === 'ssl') {
    $overrides['mail.smtp.scheme'] = 'smtps';
} elseif ($encryption !== '') {
    $overrides['mail.smtp.scheme'] = 'smtp';
}

$dbHost = envValue('DB_HOST');
if ($dbHost === null || $dbHost === '') {
    $dbHost = 'db-azuriom';
}
$dbPort = envValue('DB_PORT');
if ($dbPort === null || $dbPort === '') {
    $dbPort = '3306';
}

$dsn = 'mysql:host=' . $dbHost
    . ';port=' . $dbPort
    . ';dbname=' . envValue('DB_DATABASE');

$pdo = new PDO($dsn, envValue('DB_USERNAME'), envValue('DB_PASSWORD'), [
    PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
]);

$stmt = $pdo->prepare(
    'INSERT INTO settings (name, value) VALUES (?, ?)
     ON DUPLICATE KEY UPDATE value = ?'
);

foreach ($overrides as $name => $value) {
    if ($value === null || $value === '') {
        continue;
    }
    $stmt->execute([$name, $value, $value]);
}
