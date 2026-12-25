use strict;
use warnings;
use utf8;
use JSON::PP;
use Encode qw(decode);
use File::Basename qw(basename);
use File::Spec;
use POSIX qw(_exit);
use Time::HiRes qw(sleep time);
binmode STDOUT, ':raw';
my ($mode,$site,$preferred,$root)=@ARGV;
my $home=$ENV{HOME};
my $json=JSON::PP->new->utf8;
sub emit {
    my ($path,$message)=@_;
    print $json->encode({path=>decode('UTF-8',$path),message=>$message});
    exit;
}
sub normalize {
    my $value=shift//'';
    $value =~ s/^\s+|\s+$//g;
    $value =~ s{^~/}{$home/};
    return $value;
}
$site=normalize($site);
$preferred=normalize($preferred);
my %seen;
my @candidates;
sub add {
    my ($path)=@_;
    return unless defined $path && $path =~ m{^/} && -f $path && -x _ && !$seen{$path}++;
    push @candidates,$path;
}
sub entries {
    my ($path,$pattern)=@_;
    opendir(my $dh,$path) or return ();
    my @files=grep { /$pattern/ } readdir $dh;
    closedir $dh;
    return sort {
        my @x=split /\./,$a; my @y=split /\./,$b;
        $x[0]=~s/^php//; $y[0]=~s/^php//;
        ($y[0]<=>$x[0]) || (($y[1]//0)<=>($x[1]//0)) || (($y[2]//0)<=>($x[2]//0))
    } @files;
}
my $automatic=($site eq '' || $site eq 'php');
my $explicit=$automatic ? $preferred : $site;
my @folders=("$home/Library/Application Support/Herd/bin","$home/.config/herd/bin",
    '/opt/local/bin','/usr/local/bin','/opt/homebrew/bin','/usr/bin',
    grep {m{^/} && !m{/\.\.?(/|$)}} split /:/,($ENV{LYNKO_INHERITED_PATH}//$ENV{FARO_INHERITED_PATH}//''));
my $managed="$home/Library/Application Support/Lynko/Runtimes/php";
if ($explicit =~ m{^/}) { add($explicit) }
elsif ($explicit =~ /^php[0-9]{2,3}$/) { add("$_/$explicit") for @folders }
if ($automatic || $mode eq 'list') {
    add("$managed/$_/bin/php") for entries($managed,qr/^\d+\.\d+\.\d+$/);
    add("$_/php") for @folders;
    for my $folder (@folders) {
        add("$folder/$_") for entries($folder,qr/^php[0-9]{2,3}$/);
    }
}
if ($mode eq 'list') {
    print $json->encode([map {decode('UTF-8',$_)} @candidates]);
    exit;
}
die 'Modo inválido' unless $mode eq 'resolve';
if (defined $root && length $root) {
    emit('','No se encontró la carpeta del sitio. Revisa su ubicación en Finder.') unless -d $root;
    chdir $root or emit('','Lynko no tiene acceso a la carpeta del sitio.');
}
my $resolution_deadline=time()+6.5;
sub works {
    my $path=shift;
    my $pid=fork();
    return 0 unless defined $pid;
    if(!$pid) {
        open STDIN,'<','/dev/null' or _exit(1);
        open STDOUT,'>','/dev/null' or _exit(1);
        open STDERR,'>','/dev/null' or _exit(1);
        local $ENV{XDEBUG_MODE}='off';
        exec {$path} $path,'-r','exit(PHP_SAPI === "cli" ? 0 : 1);' or _exit(1);
    }
    return 0 if time()>=$resolution_deadline;
    my $end=time()+0.8;
    $end=$resolution_deadline if $end>$resolution_deadline;
    while(time()<$end) {
        my $result=waitpid($pid,POSIX::WNOHANG());
        return $? == 0 if $result==$pid;
        return 0 if $result<0;
        sleep 0.03;
    }
    kill 'TERM',$pid;
    my $grace=time()+0.15;
    while(time()<$grace) {
        my $result=waitpid($pid,POSIX::WNOHANG());
        return 0 if $result==$pid || $result<0;
        sleep 0.02;
    }
    kill 9,$pid;
    waitpid($pid,0);
    return 0;
}
for my $path (@candidates) {
    last if time()>=$resolution_deadline;
    emit($path,'') if works($path);
}
if (time()>=$resolution_deadline) {
    emit('','La comprobación de PHP superó el tiempo disponible. Revisa el ejecutable configurado o selecciona otra versión.');
}
if (!$automatic) {
    emit('','La versión de PHP fijada para este sitio no funciona. En Sitios → Versión de PHP elige Automático u otro ejecutable.');
}
emit('',@candidates ? 'Los ejecutables de PHP detectados no pudieron iniciarse. Elige otra versión en Sitios.' : 'No se encontró PHP CLI. En PHP instala una versión y pulsa Usar, o elige el ejecutable en Sitios.');
