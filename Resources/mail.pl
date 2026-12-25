use strict;
use warnings;
use Cwd qw(abs_path);
use utf8;
use JSON::PP;
use MIME::Base64 qw(decode_base64);
use MIME::QuotedPrint qw(decode_qp);
use Encode qw(decode FB_DEFAULT);
my $mode=shift @ARGV;
my $json=JSON::PP->new->utf8;
binmode STDOUT,':raw';
sub decoded {
    my ($bytes,$charset)=@_;
    my $value=eval { decode($charset||'UTF-8',$bytes,FB_DEFAULT) };
    return defined $value ? $value : decode("UTF-8",$bytes,FB_DEFAULT);
}
sub word {
    my ($enc,$type,$chunk)=@_;
    if(lc($type) eq 'b'){return decoded(decode_base64($chunk),$enc)}
    $chunk =~ tr/_/ /;
    return decoded(decode_qp($chunk),$enc);
}
sub title {
    my $txt=decoded($_[0]//'','UTF-8');
    $txt =~ s/(\?=)\s+(?==\?)/$1/g;
    $txt =~ s{=\?([^?]+)\?([QqBb])\?([^?]*)\?=}{word($1,$2,$3)}ge;
    $txt =~ s/[\x00-\x1F]+/ /g;
    return substr($txt,0,1024);
}
sub headers {
    my ($head)=@_;
    $head //= '';
    $head =~ s/\r?\n[ \t]+/ /g;
    my %h;
    for(split /\r?\n/,$head) {
        if(/^([A-Za-z0-9-]+):\s*(.*)$/){$h{lc($1)}=$2}
    }
    return \%h;
}
sub param {
    my ($s,$key)=@_;
    return ($1//$2//'') if $s =~ /(?:^|;)\s*\Q$key\E\s*=\s*(?:"([^"]*)"|([^;\s]+))/i;
    return '';
}
sub read_file {
    my ($path,$max,$truncate)=@_;
    return undef if !defined($path) || -l $path || !-f $path || $path !~ /\.eml$/i;
    my $root=abs_path($ENV{LYNKO_MAIL_ROOT}//$ENV{FARO_MAIL_ROOT}//'') or return undef;
    my $real=abs_path($path) or return undef;
    return undef unless index($real,$root.'/')==0;
    my $size=-s $real;
    return undef unless defined($size) && $size>=0 && $size<=10485760;
    return undef if !$truncate && $size>$max;
    open(my $f,'<:raw',$real) or return undef;
    my $bytes='';
    my $read=read($f,$bytes,$max+($truncate ? 0 : 1));
    return undef unless defined($read) && ($truncate || $read<=$max);
    return $bytes;
}
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
my %rules;
sub add_rule {
    my ($key,$root)=@_;
    $rules{lc $key}{$root}=1;
}
sub load_sites {
    my $file=($ENV{LYNKO_MAIL_SITES}//$ENV{FARO_MAIL_SITES}) or return;
    open my $sites,'<:raw',$file or return;
    my $list=eval { local $/; decode_json(<$sites>) };
    return unless ref($list) eq 'ARRAY';
    for my $site (@$list) {
        my $root=$site->{root} or next;
        my $path=encode_utf8($root);
        for my $prefix ('lynko','faro') { add_rule('host:'.$prefix.'-'.substr(sha256_hex($path),0,16).'.test',$root); }
        next unless -f "$path/.env";
        open my $env,'<:encoding(UTF-8)',"$path/.env" or next;
        my %v;
        while (<$env>) {
            next unless /^\s*(APP_NAME|APP_URL|MAIL_FROM_NAME|MAIL_FROM_ADDRESS|MAIL_EHLO_DOMAIN)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s#]+))/;
            $v{$1}=$2//$3//$4;
        }
        my $host=$v{MAIL_EHLO_DOMAIN}||'';
        if (!$host && ($v{APP_URL}//'') =~ m{^https?://([\w.-]+)}i) { $host=$1 }
        add_rule("host:$host",$root) if $host && $host !~ /^(?:localhost|[\d.]+|(?:lynko|faro)-.*\.test)$/i;
        my $name=$v{MAIL_FROM_NAME}//'';
        my $app=$v{APP_NAME}//'';
        $name =~ s/\x24\{APP_NAME\}/$app/g;
        my $address=$v{MAIL_FROM_ADDRESS}||'';
        add_rule("from:$address",$root) if $address;
        add_rule("pair:$name<$address>",$root) if $name && $address;
    }
}
sub project {
    my ($id,$sender)=@_;
    my @keys;
    if ($id =~ /--([a-z0-9.-]+)\.eml$/i) {
        my $host=$1;
        push @keys,"host:$host";
        return undef if $host =~ /^(?:lynko|faro)-[a-f0-9]{16}\.test$/i && !$rules{"host:$host"};
    }
    if ($sender =~ /^"?([^"<>]*?)"?\s*<([^<>]+)>$/) {
        push @keys,"pair:$1<$2>","from:$2";
    } else { push @keys,"from:$sender" }
    for my $key (@keys) {
        my $hits=$rules{lc $key} or next;
        return (keys %$hits)[0] if keys(%$hits)==1;
    }
    return undef;
}
if ($mode eq 'index'){
    load_sites();
    my @list;
    for my $path (@ARGV){
        my $buf=read_file($path,65536,1);
        next unless defined $buf;
        my ($head)=split /\r?\n\r?\n/,$buf,2;
        my $h=headers($head);
        my ($id)=$path =~ m{([^/]+)$};
        push @list,{project=>project($id,title($h->{from})),id=>decoded($id,'UTF-8'),subject=>title($h->{subject})||'(Sin asunto)',sender=>title($h->{from}),recipient=>title($h->{to}),time=>0+((stat($path))[9]//0)};
    }
    print $json->encode(\@list);
    exit;
}
my $path=shift @ARGV;
my $bytes=read_file($path,10485760);
die "No se pudo leer el correo" unless defined $bytes;
my ($plain,$html)=('','');
my @files;
my $count=0;
sub part {
    my ($source,$depth)=@_;
    return if $depth>10 || ++$count>160;
    my ($head,$body)=split /\r?\n\r?\n/,$source,2;
    $body //= '';
    my $h=headers($head);
    my $ct=$h->{'content-type'}//'text/plain';
    my $disp=$h->{'content-disposition'}//'';
    my $boundary=param($ct,'boundary');
    if ($ct =~ m{^multipart/}i && length($boundary) && length($boundary)<200) {
        my @pieces=split /^--\Q$boundary\E(?:--)?[ \t]*\r?$/m,$body,162;
        shift @pieces;
        pop @pieces if @pieces && $body =~ /^--\Q$boundary\E--[ \t]*\r?$/m;
        for my $p(@pieces){
            last if $count>160;
            $p =~ s/^\n//;
            $p =~ s/\r?\n$//;
            part($p,$depth+1);
        }
        return;
    }
    my $transfer=lc($h->{'content-transfer-encoding'}//'');
    $body=decode_base64($body) if $transfer =~ /base64/;
    $body=decode_qp($body) if $transfer =~ /quoted-printable/;
    my $filename=param($disp,'filename')||param($ct,'name');
    if ($filename || $disp =~ /^attachment/i || $ct !~ m{^text/(?:plain|html)\b}i){
        if ($mode eq 'attachment' && defined $ARGV[0] && $ARGV[0] eq scalar(@files)){
            print $body;
            exit;
        }
        my $name=title($filename)||'adjunto-'.(1+@files);
        $name =~ s{[/:\\]}{_}g;
        push @files,$name;
        return;
    }
    my $text=decoded(substr($body,0,524288),param($ct,'charset'));
    if($ct =~ m{^text/html}i){$html=$text unless length $html}
    else { $plain=$text unless length $plain }
}
part($bytes,0);
exit 1 if $mode ne 'detail';
if(!length($plain) && length($html)){
    $plain=$html;
    $plain =~ s{<(script|style)\b[^>]*>.*?</\1>}{}gis;
    $plain =~ s{<(?:br|/p|/div|/tr|/li)\b[^>]*>}{\n}gi;
    $plain =~ s{<[^>]*>}{}g;
    $plain =~ s/&nbsp;/ /gi;
    $plain =~ s/&lt;/</gi; $plain =~ s/&gt;/>/gi; $plain =~ s/&amp;/&/gi;
}
my ($head)=split /\r?\n\r?\n/,$bytes,2;
print $json->encode({text=>substr($plain,0,100000),html=>$html,headers=>decoded(substr($head,0,65536),'UTF-8'),files=>\@files,shortened=>(length($plain)>100000 || length($html)>=524288 ? 1 : 0)});
