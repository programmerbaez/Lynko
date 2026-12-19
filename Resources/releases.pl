use strict;
use warnings;
use utf8;
use JSON::PP;
use File::Temp qw(tempfile);
my $api='https://api.github.com/repositories/1502829443';
my $repo='https://github.com/programmerbaez/Faro';
my ($installed,$arch,$fixture)=@ARGV;
my $json=JSON::PP->new->utf8;
binmode STDOUT,':raw';
sub answer {
    my ($state,$message,%extra)=@_;
    print $json->encode({state=>$state,message=>$message,%extra});
    exit;
}
sub readjson {
    my ($path)=@_;
    open(my $f,'<:raw',$path) or die "$!";
    local $/;
    return $json->decode(<$f>);
}
sub request {
    my ($path)=@_;
    my ($fh,$file)=tempfile(UNLINK=>1);
    close $fh;
    open(my $stream,'-|','/usr/bin/curl','-q','--proto','=https','-sS','--connect-timeout','8','--max-time','25','--max-filesize','4194304','-A',"Lynko/$installed",'-H','Accept: application/vnd.github+json','-o',$file,'-w','%{http_code}',"$api$path") or die "$!";
    local $/;
    my $code=<$stream>;
    close $stream or answer('error','Sin conexión con GitHub. Inténtalo de nuevo.');
    if ($code eq '404' && $path ne '') {
        my $info=request('');
        answer('empty','Sin versiones estables publicadas.') if ($info->{full_name}//'') =~ m{^programmerbaez/(?:Faro|Lynko)\z};
    }
    answer('error','Límite de consultas o acceso denegado por GitHub.') if $code eq '403' || $code eq '429';
    answer('error',"No se pudo consultar GitHub (HTTP $code).") unless $code eq '200';
    return readjson($file);
}
sub newer {
    my @x=split /\./,$_[0]; my @y=split /\./,$_[1];
    for (0..2) { return $x[$_]>$y[$_] if $x[$_]!=$y[$_] }
    return 0;
}
die 'Argumentos inválidos' unless $installed =~ /^\d+\.\d+\.\d+$/ && $arch =~ /^(x86_64|arm64)$/;
my $r=defined $fixture ? readjson($fixture) : request('/releases/latest');
my $tag=$r->{tag_name}//'';
answer('empty','Sin versiones estables publicadas.') if $r->{draft} || $r->{prerelease};
answer('error','La etiqueta de GitHub debe tener el formato v1.2.3.') unless $tag =~ /^v?([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})\z/;
my $version=$1;
answer('current','Tienes la versión estable más reciente o una posterior.') unless newer($version,$installed);
if (($r->{html_url}//"") eq "https://github.com/programmerbaez/Lynko/releases/tag/$tag") {
    $repo="https://github.com/programmerbaez/Lynko";
}
my %details=(version=>$version,notes=>substr($r->{body}//'',0,6000),link=>"$repo/releases/tag/$tag");
for my $platform ($arch,'universal') {
    my $name="Lynko-$version-macOS-$platform.zip";
    my $url="$repo/releases/download/$tag/$name";
    for my $a (@{$r->{assets}||[]}) {
        next unless ($a->{name}//'') eq $name && ($a->{state}//'') eq 'uploaded';
        next unless ($a->{browser_download_url}//'') eq $url;
        next unless ($a->{size}//0)>0 && $a->{size}<=268435456;
        next unless ($a->{digest}//'') =~ /^sha256:([0-9a-f]{64})\z/;
        answer('ready',"Lynko $version está disponible.",%details,url=>$url,digest=>$1,size=>0+$a->{size});
    }
}
answer('missing',"Se publicó Lynko $version. Falta un ZIP verificable para $arch.",%details);
