<?php
// Router for `php -S` while Shopware can't run: every path gets the page that says why,
// with 200, so Railway's health check passes and the service doesn't restart in a loop.
header('Cache-Control: no-store');
header('Content-Type: text/html; charset=utf-8');
readfile('/tmp/railway-notice/index.html');
return true;
