use strict;
use warnings;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Basename qw(dirname);
use JSON::PP;
use Test::More;
use Time::HiRes qw(time);
my $home=tempdir(CLEANUP=>1);
$ENV{HOME}=$home;
$ENV{LYNKO_INHERITED_PATH}='';
# Evita que un PHP preinstalado en el runner contamine los fixtures aislados.
$ENV{LYNKO_TEST_DISABLE_SYSTEM_PHP}=1;
my $root="$home/Proyectos de Software/SGI Billar";
make_path($root);
my $unicode_root="$home/Proyectos ñ/Aplicación 漢字";
make_path($unicode_root);
my $support="$home/Library/Application Support";
my $herd="$support/Herd/bin/php84";
my $herd82="$support/Herd/bin/php82";
my $managed86="$support/Lynko/Runtimes/php/8.6.1/bin/php";
my $managed83="$support/Lynko/Runtimes/php/8.3.12/bin/php";
my $manual="$home/Mi PHP/php";
sub make_php {
    my ($name,$version,$exit)=@_;
    $exit//=0;
    make_path(dirname($name));
    open my $f,'>',$name or die $!;
    print $f "#!/bin/sh\nprintf '%s\\n' '$version'\nexit $exit\n";
    close $f;
    chmod 0755,$name;
}
sub make_slow_php {
    my ($name)=@_;
    make_path(dirname($name));
    open my $f,'>',$name or die $!;
    print $f "#!/bin/sh\nexec /usr/bin/perl -e 'sleep 4'\n";
    close $f;
    chmod 0755,$name;
}
sub resolve {
    my ($site,$global,$path,$mode)=@_;
    open my $f,'-|',$^X,'Resources/resolve-php.pl',$mode//'resolve',$site,$global,$path//$root or die $!;
    local $/; return decode_json(<$f>);
}
make_php($herd,'8.4.0');
is(resolve('php','php')->{path},$herd,'Herd versionado y ruta con espacios');
is(resolve('php','php',$unicode_root)->{path},$herd,'ruta Unicode');
make_php($managed86,'8.6.1');
is(resolve('php','php')->{path},$managed86,'sin restricciones conserva la versión más reciente');
make_php($managed86,'8.6.1',1);
make_slow_php($herd);
my $started=time();
my $after_slow=resolve('php','php')->{path};
ok($after_slow ne $herd,'omite un PHP bloqueado y continúa buscando alternativas');
ok(time()-$started < 2,'el ejecutable bloqueado no retrasa la resolución más de dos segundos');

make_php($managed86,'8.6.1');
make_php($managed83,'8.3.12');
make_php($herd,'8.4.0');
make_php($herd82,'8.2.3');
make_php($manual,'8.6.1');

# SICEFA-like project: Composer requires PHP >=8.3 and a locked dependency
# excludes PHP 8.5+, so automatic mode must choose the lowest compatible runtime.
open my $composer,'>',$root.'/composer.json' or die $!;
print $composer <<'JSON';
{
  "require": {"php": "^8.3"},
  "require-dev": {"php": ">=8.3"}
}
JSON
close $composer;
open my $lock,'>',$root.'/composer.lock' or die $!;
print $lock <<'JSON';
{
  "platform": {"php": ">=8.3"},
  "platform-dev": {"php": ">=8.3"},
  "packages": [
    {"name": "vendor/runtime-compat", "require": {"php": ">=8.3 <8.5"}}
  ],
  "packages-dev": [
    {"name": "vendor/test-runtime", "require": {"php": ">=8.3"}}
  ]
}
JSON
close $lock;
is(resolve('php','php',$root)->{path},$managed83,
   'Composer selecciona la versión más baja que satisface el proyecto y las dependencias bloqueadas');
is(resolve('php','php',$root)->{version},'8.3.12',
   'devuelve la versión real del PHP automático seleccionado');

# If no installed PHP satisfies Composer, fail clearly instead of silently
# starting with a newer incompatible runtime.
open $composer,'>',$root.'/composer.json' or die $!;
print $composer '{"require":{"php":"^8.7"}}';
close $composer;
my $incompatible=resolve('php','php',$root);
is($incompatible->{path},'','no arranca con PHP incompatible con Composer');
like($incompatible->{message},qr/restricciones de Composer/,'explica que ninguna versión satisface Composer');

# Explicit per-site selection remains authoritative, even when it conflicts
# with Composer metadata; manual choice is never silently replaced.
is(resolve($managed86,'php',$root)->{path},$managed86,'la selección manual se respeta frente a Composer');
is(resolve($managed86,'php',$root)->{version},'8.6.1','devuelve la versión real de la selección manual');

unlink $root.'/composer.json';
unlink $root.'/composer.lock';
is(resolve('php',$manual)->{path},$manual,'el sitio en Automático sigue usando la preferencia global');
is(resolve($herd,$manual)->{path},$herd,'se conserva PHP fijado por sitio');
is(resolve('php84','php')->{path},$herd,'nombre versionado');
make_php($manual,'8.6.1',1);
is(resolve('php',$manual)->{path},$managed86,'alternativa en modo automático');
is(resolve($manual,'php')->{path},'','no cambia silenciosamente la versión fijada');
is(resolve('php','php',"$root/no-existe")->{path},'','directorio ausente');
my $list=resolve('php','php',$root,'list');
ok((grep {$_ eq $herd} @$list),'Herd en selector');
done_testing();
