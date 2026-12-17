<?php
// Database checks for the Railway entrypoint, with PDO (the image has no mysql client).
//   php db.php check    -> exit 0 connected (prints "installed" or "empty"),
//                          2 credentials or database refused, 3 unreachable
//   php db.php default  -> exit 0 no user signs in with Shopware's published default
//                          password "shopware", 4 one does (prints the usernames)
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
if ($mode === 'check') {
    // The deployment helper calls a shop installed when it has system_config rows, a
    // user and a sales channel; anything less is installed (again) from scratch.
    $q = $db->prepare('SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = ? AND table_name IN (?, ?, ?)');
    $q->execute([$name, 'system_config', 'user', 'sales_channel']);
    if ((int) $q->fetchColumn() < 3) {
        echo "empty\n";
        exit(0);
    }
    $users = (int) $db->query('SELECT COUNT(*) FROM `user`')->fetchColumn();
    $channels = (int) $db->query('SELECT COUNT(*) FROM sales_channel')->fetchColumn();
    echo $users && $channels ? "installed\n" : "empty\n";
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
