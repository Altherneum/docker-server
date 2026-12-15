#!/usr/bin/env php
<?php
/**
 * Synchronise les réglages mail d'Azuriom depuis les variables du .env.
 * Seules les clés mail.* sont modifiées ; le reste des settings n'est pas touché.
 */

declare(strict_types=1);

function envValue(string $name): ?string
{
    $value = getenv($name);

    if ($value === false) {
        return null;
    }

    return $value;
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
    'mail.smtp.password' => envValue('MAIL_PASSWORD'),
];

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
