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
    my ($path,$message,$version)=@_;
    print $json->encode({path=>decode('UTF-8',$path),message=>$message,version=>$version});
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
    '/opt/local/bin','/usr/local/bin','/opt/homebrew/bin',
    ($ENV{LYNKO_TEST_DISABLE_SYSTEM_PHP} ? () : '/usr/bin'),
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

# Composer metadata is read-only. Each declared PHP requirement is evaluated
# independently so the selected CLI satisfies the root project and locked packages.
sub read_json_file {
    my ($file)=@_;
    open my $fh,'<',$file or return (undef,"No se pudo leer $file.");
    local $/;
    my $raw=<$fh>;
    close $fh;
    my $data=eval { decode_json($raw) };
    return (undef,"El archivo $file no contiene JSON válido.") if $@ || ref($data) ne 'HASH';
    return ($data,undef);
}
sub add_php_requirement {
    my ($list,$value,$source)=@_;
    return unless defined $value;
    return unless !ref($value) && length("$value");
    push @$list,{value=>"$value",source=>$source};
}
sub project_php_requirements {
    my ($folder)=@_;
    my @requirements;
    my $composer=File::Spec->catfile($folder,'composer.json');
    if (-e $composer) {
        my ($data,$error)=read_json_file($composer);
        return (undef,$error) if $error;
        for my $section (qw(require require-dev)) {
            next unless ref($data->{$section}) eq 'HASH';
            add_php_requirement(\@requirements,$data->{$section}{php},"composer.json $section.php");
        }
    }
    my $lock=File::Spec->catfile($folder,'composer.lock');
    if (-e $lock) {
        my ($data,$error)=read_json_file($lock);
        return (undef,$error) if $error;
        for my $section (qw(platform platform-dev)) {
            next unless ref($data->{$section}) eq 'HASH';
            add_php_requirement(\@requirements,$data->{$section}{php},"composer.lock $section.php");
        }
        for my $section (qw(packages packages-dev)) {
            next unless ref($data->{$section}) eq 'ARRAY';
            for my $package (@{$data->{$section}}) {
                next unless ref($package) eq 'HASH' && ref($package->{require}) eq 'HASH';
                my $name=$package->{name}//'dependencia';
                add_php_requirement(\@requirements,$package->{require}{php},"composer.lock $name require.php");
            }
        }
    }
    return (\@requirements,undef);
}
sub parse_version {
    my ($value)=@_;
    return unless defined $value;
    $value =~ s/^\s*[vV]//;
    return unless $value =~ /^(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:[-+][0-9A-Za-z.-]+)?$/;
    my $count=defined($3)?3:(defined($2)?2:1);
    return ([0+$1,defined($2)?0+$2:0,defined($3)?0+$3:0],$count);
}
sub compare_version {
    my ($a,$b)=@_;
    for my $i (0..2) {
        return $a->[$i] <=> $b->[$i] if $a->[$i] != $b->[$i];
    }
    return 0;
}
sub next_bound {
    my ($parts,$index)=@_;
    my @upper=@$parts;
    $upper[$index]++;
    for my $i ($index+1..2) { $upper[$i]=0 }
    return \@upper;
}
sub branch_matches {
    my ($version,$branch)=@_;
    $branch =~ s/^\s+|\s+$//g;
    return 1 if $branch eq '' || $branch eq '*';
    if ($branch =~ /^(\d+(?:\.\d+){0,2})\s+-\s+(\d+(?:\.\d+){0,2})$/) {
        my ($low)=parse_version($1);
        my ($high,$count)=parse_version($2);
        return 0 if compare_version($version,$low)<0;
        my $upper=$count<3 ? next_bound($high,$count-1) : $high;
        return compare_version($version,$upper)<0 if $count<3;
        return compare_version($version,$upper)<=0;
    }
    my @checks;
    while (length $branch) {
        $branch =~ s/^[\s,]+//;
        last unless length $branch;
        if ($branch =~ s/^(>=|<=|!=|==|>|<|=|\^|~)\s*(\*|\d+(?:\.\d+){0,2}(?:\.\*)?)//) {
            my ($operator,$raw)=($1,$2);
            return 0 if $raw eq '*' && $operator ne '=';
            my $wildcard=($raw =~ s/\.\*$//);
            my ($parts,$count)=parse_version($raw);
            return 0 unless $parts;
            return 0 if $wildcard && $operator && $operator ne '=' && $operator ne '==';
            if ($operator eq '^' || $operator eq '~' || $wildcard || (!$operator && $count<3)) {
                push @checks,['>=',$parts];
                my $index;
                if ($operator eq '^') {
                    $index=$parts->[0]>0 ? 0 : ($parts->[1]>0 ? 1 : 2);
                } elsif ($operator eq '~') {
                    $index=$count>=3 ? 1 : 0;
                } else {
                    $index=$count-1;
                }
                push @checks,['<',next_bound($parts,$index)];
            } elsif (!$operator || $operator eq '=' || $operator eq '==') {
                push @checks,['=',$parts];
            } else {
                push @checks,[$operator,$parts];
            }
            next;
        }
        return 0;
    }
    for my $check (@checks) {
        my ($operator,$bound)=@$check;
        my $comparison=compare_version($version,$bound);
        return 0 if $operator eq '>=' && $comparison<0;
        return 0 if $operator eq '<=' && $comparison>0;
        return 0 if $operator eq '>' && $comparison<=0;
        return 0 if $operator eq '<' && $comparison>=0;
        return 0 if $operator eq '=' && $comparison!=0;
        return 0 if $operator eq '!=' && $comparison==0;
    }
    return @checks ? 1 : 0;
}
sub satisfies_constraint {
    my ($version,$constraint)=@_;
    my @alternatives=split /\s*\|\|?\s*/,$constraint;
    return 0 unless @alternatives;
    for my $branch (@alternatives) {
        return 1 if branch_matches($version,$branch);
    }
    return 0;
}
my $resolution_deadline=time()+6.5;
sub probe_version {
    my ($path)=@_;
    pipe(my $reader,my $writer) or return;
    my $pid=fork();
    return unless defined $pid;
    if(!$pid) {
        close $reader;
        open STDIN,'<','/dev/null' or _exit(1);
        open STDERR,'>','/dev/null' or _exit(1);
        open STDOUT,'>&',$writer or _exit(1);
        close $writer;
        local $ENV{XDEBUG_MODE}='off';
        exec {$path} $path,'-r','echo PHP_VERSION;' or _exit(1);
    }
    close $writer;
    my $end=time()+0.8;
    $end=$resolution_deadline if $end>$resolution_deadline;
    my $status;
    while(time()<$end) {
        my $result=waitpid($pid,POSIX::WNOHANG());
        if($result==$pid) { $status=$?; last }
        if($result<0) { close $reader; return }
        sleep 0.03;
    }
    if (!defined $status) {
        kill 'TERM',$pid;
        my $grace=time()+0.15;
        while(time()<$grace) {
            my $result=waitpid($pid,POSIX::WNOHANG());
            if($result==$pid || $result<0) { $status=1; last }
            sleep 0.02;
        }
        if(!defined $status) {
            kill 9,$pid;
            waitpid($pid,0);
        }
        close $reader;
        return;
    }
    local $/;
    my $version=<$reader>;
    close $reader;
    return if $status != 0;
    $version//= '';
    $version =~ s/\s+//g;
    my ($parsed)=parse_version($version);
    return unless $parsed;
    return ($version,$parsed);
}
my ($requirements,$metadata_error)=$automatic ? project_php_requirements($root) : ([],undef);
emit('',$metadata_error) if $metadata_error;
my @probed;
for my $path (@candidates) {
    last if time()>=$resolution_deadline;
    my ($version,$parsed)=probe_version($path);
    push @probed,{path=>$path,version=>$version,parts=>$parsed} if defined $version;
    if (!$automatic && @probed) { emit($path,'',$probed[0]{version}) }
}
if (time()>=$resolution_deadline) {
    emit('','La comprobación de PHP superó el tiempo disponible. Revisa el ejecutable configurado o selecciona otra versión.');
}
if ($automatic && @$requirements) {
    my @compatible;
    CANDIDATE: for my $candidate (@probed) {
        for my $requirement (@$requirements) {
            unless (satisfies_constraint($candidate->{parts},$requirement->{value})) {
                next CANDIDATE;
            }
        }
        push @compatible,$candidate;
    }
    if (@compatible) {
        # Prefer the lowest installed PHP that satisfies the project and its locked packages.
        @compatible=sort {compare_version($a->{parts},$b->{parts}) || $a->{path} cmp $b->{path}} @compatible;
        emit($compatible[0]{path},'',$compatible[0]{version});
    }
    my @constraints=map {$_->{source}.': '.$_->{value}} @$requirements;
    my @versions=map {$_->{version}} @probed;
    my $detail=@versions ? ' Versiones detectadas: '.join(', ',@versions).'.' : ' No se pudo ejecutar ningún PHP detectado.';
    emit('','Ninguna versión de PHP instalada satisface las restricciones de Composer ('.join('; ',@constraints).').'.$detail.' Selecciona manualmente una versión compatible o instala una que cumpla los requisitos.');
}
if (@probed) {
    # Without Composer PHP constraints, preserve the previous newest-first resolution order.
    emit($probed[0]{path},'',$probed[0]{version});
}
if (!$automatic) {
    emit('','La versión de PHP fijada para este sitio no funciona. En Sitios → Versión de PHP elige Automático u otro ejecutable.');
}
emit('','No se encontró PHP CLI ejecutable. Instala una versión o selecciona el ejecutable en Sitios.');
