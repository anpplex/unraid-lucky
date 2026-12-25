<?php
declare(strict_types=1);

$rootPrefix = getenv('LUCKY_ROOT_PREFIX');
$rootPrefix = ($rootPrefix !== false) ? rtrim($rootPrefix, '/') : '';

$plugin = 'unraid-lucky';
$bootDir = $rootPrefix . '/boot/config/plugins/' . $plugin;
$pluginDir = $rootPrefix . '/usr/local/emhttp/plugins/' . $plugin;
$cfgFile = $bootDir . '/' . $plugin . '.cfg';
$ctl = $pluginDir . '/scripts/luckyctl';
$varIni = $rootPrefix . '/var/local/emhttp/var.ini';

if (!headers_sent()) {
    header('Content-Type: application/json; charset=utf-8');
}

function lucky_json_reply(bool $ok, string $message, ?array $data = null): void
{
    echo json_encode(
        ['ok' => $ok, 'message' => $message, 'data' => $data],
        JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE
    );
    exit(0);
}

function lucky_read_csrf_token(string $varIniPath): string
{
    global $var;
    if (isset($var) && is_array($var) && !empty($var['csrf_token'])) {
        return (string)$var['csrf_token'];
    }
    if (!is_readable($varIniPath)) {
        return '';
    }
    $lines = @file($varIniPath, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES);
    if (!is_array($lines)) {
        return '';
    }
    foreach ($lines as $line) {
        $line = trim($line);
        if ($line === '' || $line[0] === '#' || $line[0] === ';') {
            continue;
        }
        if (strpos($line, 'csrf_token=') === 0) {
            $val = trim(substr($line, strlen('csrf_token=')));
            return trim($val, "\"'");
        }
    }
    return '';
}

function lucky_is_safe_custom_dir(string $dir): bool
{
    if ($dir === '' || $dir[0] !== '/') {
        return false;
    }
    if (strpos($dir, '..') !== false || strpos($dir, '//') !== false) {
        return false;
    }
    if (!preg_match('#^/[A-Za-z0-9._/-]+$#', $dir)) {
        return false;
    }
    $forbidden = [
        '/', '/boot', '/etc', '/usr', '/var', '/bin', '/sbin',
        '/lib', '/lib64', '/proc', '/sys', '/dev', '/run', '/tmp',
    ];
    foreach ($forbidden as $prefix) {
        if ($dir === $prefix || ($prefix !== '/' && strpos($dir, $prefix . '/') === 0)) {
            return false;
        }
    }
    return true;
}

function lucky_quote_cfg(string $value): string
{
    return '"' . str_replace(['\\', '"', "\n", "\r"], ['\\\\', '\\"', '', ''], $value) . '"';
}

function lucky_write_cfg(string $file, array $values): void
{
    $ordered = [
        'ENABLED',
        'DATA_DIR',
        'VARIANT',
        'CHANNEL',
        'WEB_PORT',
        'SAFE_URL',
        'UPDATE_SCHEDULE',
        'AUTO_RESTART_AFTER_UPDATE',
        'EXTRA_ARGS',
    ];
    $body = '';
    foreach ($ordered as $key) {
        $body .= $key . '=' . lucky_quote_cfg((string)($values[$key] ?? '')) . "\n";
    }
    $dir = dirname($file);
    if (!is_dir($dir)) {
        mkdir($dir, 0755, true);
    }
    $tmp = $file . '.tmp.' . getmypid();
    file_put_contents($tmp, $body, LOCK_EX);
    rename($tmp, $file);
}

function lucky_settings_from_post(array $post): array
{
    $enabled = (($post['ENABLED'] ?? 'yes') === 'no') ? 'no' : 'yes';

    $rawDir = trim((string)($post['DATA_DIR'] ?? 'auto'));
    if ($rawDir === '' || $rawDir === 'auto' || !lucky_is_safe_custom_dir($rawDir)) {
        $dataDir = 'auto';
    } else {
        $dataDir = rtrim($rawDir, '/');
    }

    $variant = (($post['VARIANT'] ?? 'lucky') === 'wanji') ? 'wanji' : 'lucky';
    $channel = (($post['CHANNEL'] ?? 'stable') === 'beta') ? 'beta' : 'stable';

    $portRaw = trim((string)($post['WEB_PORT'] ?? '16601'));
    if (!ctype_digit($portRaw) || (int)$portRaw < 1 || (int)$portRaw > 65535) {
        $webPort = '16601';
    } else {
        $webPort = (string)(int)$portRaw;
    }

    $safeUrl = trim((string)($post['SAFE_URL'] ?? ''));
    if ($safeUrl !== '') {
        if ($safeUrl[0] !== '/') {
            $safeUrl = '/' . $safeUrl;
        }
        if (!preg_match('#^/[A-Za-z0-9._/-]*$#', $safeUrl) || strpos($safeUrl, '..') !== false || $safeUrl === '/') {
            $safeUrl = '';
        }
    }

    $allowedSchedules = ['off', 'daily', 'weekly', 'monthly'];
    $schedule = (string)($post['UPDATE_SCHEDULE'] ?? 'off');
    if (!in_array($schedule, $allowedSchedules, true)) {
        $schedule = 'off';
    }

    $autoRestart = (($post['AUTO_RESTART_AFTER_UPDATE'] ?? 'yes') === 'no') ? 'no' : 'yes';

    $extraArgs = trim((string)($post['EXTRA_ARGS'] ?? ''));
    if ($extraArgs !== '' && !preg_match('/^[A-Za-z0-9._\/:=\ -]+$/', $extraArgs)) {
        $extraArgs = '';
    }

    return [
        'ENABLED' => $enabled,
        'DATA_DIR' => $dataDir,
        'VARIANT' => $variant,
        'CHANNEL' => $channel,
        'WEB_PORT' => $webPort,
        'SAFE_URL' => $safeUrl,
        'UPDATE_SCHEDULE' => $schedule,
        'AUTO_RESTART_AFTER_UPDATE' => $autoRestart,
        'EXTRA_ARGS' => $extraArgs,
    ];
}

function lucky_run_ctl(string $ctl, array $args): array
{
    if (!is_executable($ctl)) {
        return [1, 'luckyctl script is not executable: ' . $ctl];
    }
    $parts = [escapeshellcmd($ctl)];
    foreach ($args as $arg) {
        $parts[] = escapeshellarg((string)$arg);
    }
    $cmd = implode(' ', $parts) . ' 2>&1';
    $output = [];
    $code = 0;
    exec($cmd, $output, $code);
    return [$code, trim(implode("\n", $output))];
}

function lucky_parse_kv(string $text): array
{
    $data = [];
    foreach (preg_split('/\r?\n/', $text) as $line) {
        $pos = strpos($line, '=');
        if ($pos !== false) {
            $k = substr($line, 0, $pos);
            $v = substr($line, $pos + 1);
            $data[$k] = $v;
        }
    }
    return $data;
}

function lucky_tail_file(string $path, int $maxLines = 120): string
{
    if ($path === '' || !is_readable($path)) {
        return '';
    }
    $size = @filesize($path);
    if ($size === false || $size <= 0) {
        return '';
    }
    $maxBytes = 196608;
    $fp = @fopen($path, 'rb');
    if ($fp === false) {
        return '';
    }
    $offset = max(0, $size - $maxBytes);
    fseek($fp, $offset);
    if ($offset > 0) {
        fgets($fp);
    }
    $raw = stream_get_contents($fp);
    fclose($fp);
    if (!is_string($raw) || $raw === '') {
        return '';
    }
    $rows = preg_split('/\r?\n/', rtrim($raw));
    return implode("\n", array_slice($rows, -$maxLines));
}

function lucky_collect_state(string $ctl): array
{
    [, $out] = lucky_run_ctl($ctl, ['status']);
    $state = lucky_parse_kv($out);
    $state['service_log_tail'] = lucky_tail_file((string)($state['log_file'] ?? ''), 120);
    $state['ctl_log_tail'] = lucky_tail_file((string)($state['ctl_log_file'] ?? ''), 120);

    [, $backupsRaw] = lucky_run_ctl($ctl, ['list-backups']);
    $backups = [];
    if ($backupsRaw !== '') {
        foreach (preg_split('/\r?\n/', $backupsRaw) as $b) {
            $b = trim($b);
            if ($b !== '') {
                $backups[] = basename($b);
            }
        }
    }
    $state['backups'] = $backups;
    return $state;
}

$expectedCsrf = lucky_read_csrf_token($varIni);
$providedCsrf = $_POST['csrf_token'] ?? ($_SERVER['HTTP_X_CSRF_TOKEN'] ?? null);
// Unraid's auto_prepend_file (local_prepend.php) validates POST csrf_token and then unsets it.
$validatedByPrepend = (
    $providedCsrf === null
    && function_exists('csrf_terminate')
    && isset($_SERVER['REQUEST_METHOD'])
    && $_SERVER['REQUEST_METHOD'] === 'POST'
    && isset($_SERVER['SCRIPT_NAME'])
    && $_SERVER['SCRIPT_NAME'] !== '/login.php'
    && $_SERVER['SCRIPT_NAME'] !== '/auth-request.php'
);
if (!$validatedByPrepend) {
    if ($expectedCsrf === '' || !is_string($providedCsrf) || !hash_equals($expectedCsrf, $providedCsrf)) {
        lucky_json_reply(false, 'CSRF token validation failed. Please refresh the Unraid page.');
    }
}

$action = (string)($_POST['action'] ?? '');

switch ($action) {
    case 'status':
        lucky_json_reply(true, 'OK', lucky_collect_state($ctl));
        break;

    case 'check_update':
        [$code, $out] = lucky_run_ctl($ctl, ['check-update']);
        $state = lucky_collect_state($ctl);
        if ($code !== 0) {
            lucky_json_reply(false, $out !== '' ? $out : '检查上游版本失败', $state);
        }
        $info = lucky_parse_kv($out);
        $state['update_check'] = $info;
        $variantLabel = (($info['target_variant'] ?? 'lucky') === 'wanji') ? '万吉 Wanji' : '标准版 Lucky';
        if (($info['update_available'] ?? 'no') === 'yes') {
            $msg = sprintf(
                '发现可用核心：%s v%s（当前：%s，来源：%s）',
                $variantLabel,
                $info['latest_version'] ?? '-',
                ($info['installed_version'] ?? 'none') === 'none' ? '未安装' : ($info['installed_variant'] . ' v' . $info['installed_version']),
                $info['source'] ?? '-'
            );
        } else {
            $msg = sprintf('当前已是最新：%s v%s', $variantLabel, $info['latest_version'] ?? '-');
        }
        lucky_json_reply(true, $msg, $state);
        break;

    case 'save_apply':
        $settings = lucky_settings_from_post($_POST);
        lucky_write_cfg($cfgFile, $settings);
        lucky_run_ctl($ctl, ['apply-schedule']);

        $messages = ['配置已保存'];
        $code = 0;
        if ((string)($_POST['auto_bootstrap'] ?? 'no') === 'yes') {
            [$code, $out] = lucky_run_ctl($ctl, ['repair']);
            if ($out !== '') {
                $messages[] = $out;
            }
        } elseif ((string)($_POST['switch_core'] ?? 'no') === 'yes') {
            [$code, $out] = lucky_run_ctl($ctl, ['install-core']);
            if ($out !== '') {
                $messages[] = $out;
            }
        }
        $state = lucky_collect_state($ctl);
        lucky_json_reply($code === 0, implode(' · ', $messages), $state);
        break;

    case 'start':
    case 'stop':
    case 'restart':
    case 'repair':
    case 'backup':
    case 'clear_logs':
    case 'import_legacy':
    case 'install_core':
        $cmdMap = [
            'start' => 'start',
            'stop' => 'stop',
            'restart' => 'restart',
            'repair' => 'repair',
            'backup' => 'backup',
            'clear_logs' => 'clear-logs',
            'import_legacy' => 'import-legacy',
            'install_core' => 'install-core',
        ];
        [$code, $out] = lucky_run_ctl($ctl, [$cmdMap[$action]]);
        $state = lucky_collect_state($ctl);
        lucky_json_reply($code === 0, $out !== '' ? $out : ($code === 0 ? '操作已完成' : '操作失败'), $state);
        break;

    case 'rescue':
        $op = (string)($_POST['rescue_op'] ?? '');
        $arg = trim((string)($_POST['rescue_arg'] ?? ''));
        $allowedOps = [
            'unlock',
            'reset-user',
            'cancel-safe-url',
            'disable-2fa',
            'allow-internet',
            'deny-internet',
            'set-http-port',
        ];
        if (!in_array($op, $allowedOps, true)) {
            lucky_json_reply(false, '不支持的自救指令');
        }
        $ctlArgs = ['rescue', $op];
        if ($op === 'set-http-port') {
            if (!ctype_digit($arg) || (int)$arg < 1 || (int)$arg > 65535) {
                lucky_json_reply(false, '请输入有效的端口号（1 - 65535）');
            }
            $ctlArgs[] = (string)(int)$arg;
        }
        [$code, $out] = lucky_run_ctl($ctl, $ctlArgs);
        $state = lucky_collect_state($ctl);
        lucky_json_reply($code === 0, $out !== '' ? $out : ($code === 0 ? '紧急自救执行成功' : '紧急自救执行失败'), $state);
        break;

    default:
        lucky_json_reply(false, '未知操作请求');
}
