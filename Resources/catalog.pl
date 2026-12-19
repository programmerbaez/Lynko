#!/usr/bin/perl
use utf8;
use strict;
use warnings;
use JSON::PP;
use File::Path qw(make_path);
use File::Basename qw(dirname);
use File::Spec;
umask 0077;
my ($kind,$mode,$arch,$os,$active)=@ARGV;
die "Argumentos inválidos" unless $kind =~ /^(node|php)$/ && $arch =~ /^(x64|arm64)$/;
my $home=$ENV{HOME};
my $base="$home/Library/Application Support/Faro/Runtimes";
my $cache="$base/catalog";
make_path($cache);
my $json=JSON::PP->new->utf8;
my (@errors,%all,%pkg,%local,%seen);
sub read_json {
    my ($path)=@_;
    open my $fh,'<',$path or return;
    local $/;
    return eval { $json->decode(<$fh>) };
}
sub get {
    my ($name,$url,$type)=@_;
    my $file="$cache/$name.json";
    my $data=read_json($file);
    if ($mode eq 'online' || ($mode eq 'auto' && (!$data || -M $file > 0.25))) {
        my $tmp="$file.$$";
        my $ok=system('/usr/bin/curl','-q','-fsSL','--proto','=https','--proto-redir','=https','--connect-timeout','5','--max-time','15','-o',$tmp,$url)==0;
        my $next=$ok ? read_json($tmp) : undef;
        if(ref($next) eq $type && ($type eq 'ARRAY' ? @$next : keys %$next)) {
            rename $tmp,$file or die "$!";
            $data=$next;
        } else { unlink $tmp; push @errors,"$name sin actualizar"; }
    }
    if(ref($data) eq $type){return $data}
    push @errors,"Falta $name";
    return $type eq 'ARRAY' ? [] : {};
}
sub cmpver {
    my @x=split /\./,$_[0]; my @y=split /\./,$_[1];
    for(0..2){my $n=($x[$_]//0)<=>($y[$_]//0);return $n if $n}
    return 0;
}
sub branch {
    my ($maj,$min)=split /\./,$_[0];
    return ($kind eq 'php' || !$maj) ? "$maj.$min" : "$maj";
}
sub add {
    my ($v,$method,$why)=@_;
    return unless $v =~ /^\d+\.\d+\.\d+$/;
    $all{branch($v)}{$v}={version=>$v,method=>$method,reason=>$why,path=>''};
}
if ($kind eq 'node') {
    for my $entry (@{get('node','https://nodejs.org/dist/index.json','ARRAY')}) {
        my $v=$entry->{version};
        next unless $v =~ s/^v(\d+\.\d+\.\d+)$/$1/;
        my ($major)=split /\./,$v;
        my $why='';
        if (!grep {$_ eq "osx-$arch-tar"} @{$entry->{files}||[]}) {$why="Sin archivo para $arch"}
        elsif ($major>=24 && $major<=26 && cmpver($os,'13.5')<0) {$why='Requiere macOS 13.5'}
        elsif (!$entry->{npm}) {$why='Sin npm incluido'}
        add($v,$why ? '' : 'node',$why);
    }
} else {
    my $roots=get('php','https://www.php.net/releases/index.php?json&max=10000','HASH');
    my %majors=map {$_=>1} (3,4,5,7,8,keys %$roots);
    for my $major(sort {$b<=>$a} grep {/^\d{1,2}$/} keys %majors) {
        my $releases=get("php$major","https://www.php.net/releases/index.php?json&version=$major&max=1000",'HASH');
        for my $v(keys %$releases){
            if ($v !~ /^\d+\.\d+\.\d+$/) {
                my $name=$releases->{$v}{source}[0]{filename}//'';
                add($1,'','Histórico') if $name =~ /^php-(\d+\.\d+\.\d+)\.tar/;
                next;
            }
            my $source=0;
            for my $f (@{$releases->{$v}{source}||[]}) {
                $source=1 if ($f->{filename}//'') eq "php-$v.tar.gz" && ($f->{sha256}//'') =~ /^[a-f0-9]{64}$/;
            }
            my $can=$major>=7 && $source;
            add($v,$can?'source':'',$can?'Compilar con MacPorts':'Sin paquete verificable');
        }
    }
    if(-x '/opt/local/bin/port' && open(my $ph,'-|','/opt/local/bin/port','list','php[0-9]*')){
        while(<$ph>){
            next unless /^\s*php(\d{2,3})\s+\@(\d+\.\d+\.\d+)\b/;
            my ($digits,$v)=($1,$2);
            my $b=branch($v); $b=~s/\.//g;
            add($v,'port','MacPorts') if $b eq $digits;
        }
        close $ph;
    }
}
my @paths=("$base/$kind");
my @bins=("/opt/local/bin/$kind","/usr/local/bin/$kind");
unshift @bins,$active if defined $active && $active =~ m{^/} && $active =~ m{/(?:node|php\d*)$};
push @paths,"$home/.nvm/versions/node" if $kind eq 'node';
for my $folder(@paths){
    opendir(my $dh,$folder) or next;
    push @bins,map {"$folder/$_/bin/$kind"} grep {/^v?\d+\.\d+\.\d+$/} readdir $dh;
    closedir $dh;
}
if($kind eq 'php' && opendir(my $dh,'/opt/local/bin')){
    push @bins,map {"/opt/local/bin/$_"} grep {/^php\d{2,3}$/} readdir $dh;
    closedir $dh;
}
for my $bin(@bins){
    next unless -f $bin && -x _ && !$seen{$bin}++;
    open(my $fh,'-|',$bin,'--version') or next;
    my $out=join '',<$fh>;
    close $fh or next;
    next unless $out =~ /^(?:PHP |v)(\d+\.\d+\.\d+)\b/m;
    my $v=$1;
    my $b=branch($v);
    add($v,'','Local') unless exists $all{$b}{$v};
    $all{$b}{$v}{path} ||= $bin;
}
my @rows;
for my $bname(sort {cmpver($b,$a)} keys %all) {
    my $items=$all{$bname};
    my @versions=map {$items->{$_}} sort {cmpver($b,$a)} keys %$items;
    push @rows,{branch=>$bname,items=>\@versions};
}
print $json->encode({rows=>\@rows,warning=>join(' · ',@errors)});
