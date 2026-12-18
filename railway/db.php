<?php
// Database checks for the Railway entrypoint, with PDO (the image has no mysql client).
//   php db.php check    -> exit 0 connected, 2 credentials or database refused, 3 unreachable.
//                          Prints the state and whether an install was begun and not finished:
//                          "installed", "empty" (no tables) or "unfinished" (tables, but not
//                          an installed shop), then " marked" when the marker table is there.
//   php db.php begin    -> creates the marker table before an install starts
//   php db.php finish   -> drops it once the install has finished
//   php db.php reset    -> drops every table of an install that never finished, so it can
//                          start over; exit 5 (and nothing dropped) when the database holds
//                          a finished install or products, customers or orders
//   php db.php default  -> exit 0 no user signs in with Shopware's published default
//                          password "shopware", 4 one does (prints the usernames)
const MARKER = 'railway_install_unfinished';
$host = getenv('SHOPWARE_DB_HOST') ?: '';
$port = getenv('SHOPWARE_DB_PORT') ?: '3306';
$name = getenv('SHOPWARE_DB_NAME') ?: '';
try {
    $db = new PDO("mysql:host=$host;port=$port;dbname=$name;charset=utf8mb4",
        getenv('SHOPWARE_DB_USER') ?: '', getenv('SHOPWARE_DB_PASSWORD') ?: '', [
            PDO::ATTR_TIMEOUT => 5,
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        ]);
} catch (PDOException $e) {
    $code = $e->errorInfo[1] ?? 0;
    echo $code ? "$code " . preg_replace('/^SQLSTATE\[\w+\] \[\d+\] /', '', $e->getMessage()) : $e->getMessage(), "\n";
    // 1044/1045: the server answered and refused these credentials; 1049: no such database.
    exit(in_array($code, [1044, 1045, 1049, 1698], true) ? 2 : 3);
}

$mode = $argv[1] ?? '';

$tables = $db->prepare('SELECT table_name, table_type FROM information_schema.tables WHERE table_schema = ?');
$tables->execute([$name]);
$tables = $tables->fetchAll(PDO::FETCH_KEY_PAIR);
$marked = isset($tables[MARKER]);
unset($tables[MARKER]);
$rows = fn (string $table): int => isset($tables[$table]) ? (int) $db->query("SELECT COUNT(*) FROM `$table`")->fetchColumn() : 0;
// The deployment helper calls a shop installed when it has a system_config table, a user
// and a sales channel; anything less it installs (again) from scratch. Its last step of an
// install writes deployment.version.
$helperSaysInstalled = isset($tables['system_config']) && $rows('user') && $rows('sales_channel');
$helperFinished = isset($tables['system_config'])
    && $db->query("SELECT COUNT(*) FROM system_config WHERE configuration_key = 'deployment.version'")->fetchColumn() > 0;
// With the marker still there, only the helper's own last step proves the install finished:
// a user and a sales channel exist well before the theme is assigned and compiled.
$state = !$tables ? 'empty' : ($helperSaysInstalled && (!$marked || $helperFinished) ? 'installed' : 'unfinished');

if ($mode === 'check') {
    echo $state, $marked ? ' marked' : '', "\n";
    exit(0);
}
if ($mode === 'begin') {
    $db->exec('CREATE TABLE IF NOT EXISTS `' . MARKER . '` (started_at DATETIME NOT NULL)');
    $db->exec('INSERT INTO `' . MARKER . '` VALUES (UTC_TIMESTAMP())');
    exit(0);
}
if ($mode === 'finish') {
    $db->exec('DROP TABLE IF EXISTS `' . MARKER . '`');
    exit(0);
}
if ($mode === 'reset') {
    // Checked here again, whatever the caller decided: nothing is dropped from a database
    // that holds a finished install or anything a shop owner put in.
    if ($state === 'installed' || $helperFinished) {
        echo "it holds a finished Shopware install\n";
        exit(5);
    }
    foreach (['product', 'customer', 'order'] as $table) {
        if ($rows($table)) {
            echo "its $table table is not empty\n";
            exit(5);
        }
    }
    // The marker table stays: if this is cut short too, the next boot carries on.
    $db->exec('SET FOREIGN_KEY_CHECKS = 0');
    foreach ($tables as $table => $type) {
        $db->exec(($type === 'VIEW' ? 'DROP VIEW' : 'DROP TABLE') . ' `' . str_replace('`', '``', $table) . '`');
    }
    echo count($tables), "\n";
    exit(0);
}
if ($mode === 'default') {
    $weak = [];
    foreach ($db->query('SELECT username, password FROM `user` WHERE active = 1') as $row) {
        if (password_verify('shopware', (string) $row['password'])) {
            $weak[] = $row['username'];
        }
    }
    echo implode(', ', $weak), "\n";
    exit($weak ? 4 : 0);
}
exit(64);
