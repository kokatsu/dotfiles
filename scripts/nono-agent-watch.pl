# nono-agent の bwrap 内で動き、読み取り専用マウントを監視する。確認が通るたびに fd 8 へ
# ok を、外れたらそのパスを書く。外側は ok が途切れたら監視が止まったとみなす。
# マウントは外側で実体が rename や削除で置き換わると外れる (git config、エディタの保存など)。
# 引数: <監視するパス...> -- <実行するコマンド...>
use strict;
use warnings;
use IO::Poll qw(POLLPRI POLLERR);
use IO::Select;

my $mountinfo = $ENV{NONO_AGENT_MOUNTINFO} // '/proc/self/mountinfo';
my $timeout   = $ENV{NONO_AGENT_WATCH_TIMEOUT} // 10;

my @paths;
while (@ARGV) {
    my $arg = shift @ARGV;
    last if $arg eq '--';
    push @paths, $arg;
}

pipe(my $ready_r, my $ready_w) or die "pipe: $!";
my $pid = fork() // die "fork: $!";
if ($pid) {
    close($ready_w);
    open(my $alert, '>&=', 8) or die "fd 8: $!";
    close($alert);
    my $ready = IO::Select->new($ready_r)->can_read($timeout) ? <$ready_r> : undef;
    if (($ready // '') ne "ready\n") {
        kill 'KILL', $pid;
        waitpid($pid, 0);
        print STDERR "nono-agent: マウント保護の監視を開始できなかったため、起動しません\n";
        exit 1;
    }
    close($ready_r);
    exec { $ARGV[0] } @ARGV or die "exec $ARGV[0]: $!";
}

close($ready_r);
my $parent = getppid();
open(my $alert, '>&=', 8) or die "fd 8: $!";
open(my $info, '<', $mountinfo) or die "mountinfo: $!";
# 端末と標準入出力を掴んだままにしない
open(STDIN,  '<', '/dev/null');
open(STDOUT, '>', '/dev/null');
open(STDERR, '>', '/dev/null');

my $poll = IO::Poll->new;
$poll->mask($info => POLLPRI | POLLERR);
while (getppid() == $parent) {
    seek($info, 0, 0);
    my %read_only;
    while (my $line = <$info>) {
        my (undef, undef, undef, undef, $point, $options) = split / /, $line;
        $point =~ s/\\([0-7]{3})/chr(oct($1))/ge;
        $read_only{$point} = $options =~ /(?:^|,)ro(?:,|$)/;
    }
    for my $path (@paths) {
        next if $read_only{$path};
        syswrite($alert, "$path\n");
        exit 0;
    }
    syswrite($alert, "ok\n");
    if ($ready_w) {
        syswrite($ready_w, "ready\n");
        close($ready_w);
        undef $ready_w;
    }
    $poll->poll(1);
}
