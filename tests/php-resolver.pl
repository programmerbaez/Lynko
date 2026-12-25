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
my $root="$home/Proyectos de Software/SGI Billar";
make_path($root);
my $unicode_root="$home/Proyectos ñ/Aplicación 漢字";
make_path($unicode_root);
my $support="$home/Library/Application Support";
my $herd="$support/Herd/bin/php84";
my $managed="$support/Lynko/Runtimes/php/8.3.12/bin/php";
my $manual="$home/Mi PHP/php";
sub make_php {
    my ($name,$exit)=@_;
    make_path(dirname($name));
    open my $f,'>',$name or die $!;
    print $f "#!/bin/sh\nexit $exit\n";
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
make_php($herd,0);
is(resolve('php','php')->{path},$herd,'Herd versionado y ruta con espacios');
is(resolve('php','php',$unicode_root)->{path},$herd,'ruta Unicode');
make_php($managed,0);
is(resolve('php','php')->{path},$managed,'PHP privado de Lynko');
make_php($managed,1);
make_slow_php($herd);
my $started=time();
my $after_slow=resolve('php','php')->{path};
ok($after_slow ne $herd,'omite un PHP bloqueado y continúa buscando alternativas');
ok(time()-$started < 2,'el ejecutable bloqueado no retrasa la resolución más de dos segundos');
make_php($managed,0);
make_php($herd,0);
make_php($manual,0);
is(resolve('php',$manual)->{path},$manual,'el sitio anterior hereda la preferencia global');
is(resolve($herd,$manual)->{path},$herd,'se conserva PHP fijado por sitio');
is(resolve('php84','php')->{path},$herd,'nombre versionado');
make_php($manual,1);
is(resolve('php',$manual)->{path},$managed,'alternativa en modo automatico');
is(resolve($manual,'php')->{path},'','no cambia silenciosamente la version fijada');
is(resolve('php','php',"$root/no-existe")->{path},'','directorio ausente');
my $list=resolve('php','php',$root,'list');
ok((grep {$_ eq $herd} @$list),'Herd en selector');
done_testing();
