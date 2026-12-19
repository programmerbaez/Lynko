use strict;
use warnings;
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
    my ($path,$max)=@_;
    return undef if -l $path || !-f $path || $path !~ /\.eml$/i;
    open(my $f,'<:raw',$path) or return undef;
    my $bytes='';
    read($f,$bytes,$max);
    return $bytes;
}
if ($mode eq 'index'){
    my @list;
    for my $path (@ARGV){
        my $buf=read_file($path,65536);
        next unless defined $buf;
        my ($head)=split /\r?\n\r?\n/,$buf,2;
        my $h=headers($head);
        my ($id)=$path =~ m{([^/]+)$};
        push @list,{id=>decoded($id,'UTF-8'),subject=>title($h->{subject})||'(Sin asunto)',sender=>title($h->{from}),recipient=>title($h->{to}),time=>0+((stat($path))[9]//0)};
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
