<?php

require_once 'plugins/login-servers.php';

return new AdminerLoginServers([
    'Identity' => ['server' => 'identity-db', 'driver' => 'pgsql'],
    'Content' => ['server' => 'content-db', 'driver' => 'pgsql'],
    'Community' => ['server' => 'community-db', 'driver' => 'pgsql'],
    'Prayer' => ['server' => 'prayer-db', 'driver' => 'pgsql'],
    'Notifications' => ['server' => 'notifications-db', 'driver' => 'pgsql'],
]);
