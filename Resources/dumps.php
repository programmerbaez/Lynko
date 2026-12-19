<?php
// Only loaded by PHP processes started with capture enabled.
if (!function_exists('faro_dump')) {
    function faro_dump(...$values) {
        $file = getenv('FARO_DUMP');
        if (!$file) return;
        $frame = debug_backtrace(DEBUG_BACKTRACE_IGNORE_ARGS, 1)[0];
        $entry = date('H:i:s').' '.($frame['file'] ?? '?').':'.($frame['line'] ?? 0)."\n";
        foreach ($values as $value) {
            try {
                if (class_exists(\Symfony\Component\VarDumper\Cloner\VarCloner::class)) {
                    $clone = new \Symfony\Component\VarDumper\Cloner\VarCloner();
                    $clone->setMaxItems(300);
                    $dumper = new \Symfony\Component\VarDumper\Dumper\CliDumper();
                    $dumper->setColors(false);
                    $entry .= $dumper->dump($clone->cloneVar($value), true);
                } else $entry .= print_r($value, true);
            } catch (\Throwable $e) { $entry .= $e->getMessage(); }
        }
        clearstatcache(true, $file);
        if (@filesize($file) > 5242880) @rename($file, $file.'.old');
        @file_put_contents($file, substr($entry, 0, 65536)."\n", FILE_APPEND | LOCK_EX);
    }
}
$autoload = getenv('FARO_AUTOLOAD');
if ($autoload && is_file($autoload)) {
    require_once $autoload;
    if (class_exists(\Symfony\Component\VarDumper\VarDumper::class)) {
        \Symfony\Component\VarDumper\VarDumper::setHandler(static function ($value, $label = null) {
            if ($label !== null) faro_dump($label, $value);
            else faro_dump($value);
        });
    }
}
