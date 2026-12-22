#!/usr/bin/env perl
# live-preview.pl KEY: draw a stream of screens in an fzf preview without
# flicker. Frames arrive on stdin ending in a form feed, each a header, a
# line holding \x1e, then a captured terminal screen.
#
# A frame is drawn only once it is complete and only if it changed. It is cut
# to exactly fill the preview, header first and then the newest rows, so
# nothing scrolls. The last frame for KEY is kept and drawn at once next time,
# which hides the wait when fzf restarts the preview.
use strict;
use warnings;
use utf8;
use Encode qw(decode encode);

my $key = shift // 'none';
$key =~ s/[^\w.-]/_/g;
my $dir = ($ENV{XDG_CACHE_HOME} || "$ENV{HOME}/.cache") . '/live-preview';
my $rows = $ENV{FZF_PREVIEW_LINES}   || 40;
my $cols = $ENV{FZF_PREVIEW_COLUMNS} || 80;
mkdir $dir;
my $file = "$dir/$key-${cols}x$rows";
$SIG{PIPE} = sub { exit 0 };
$| = 1;

my $sgr = qr/\e\[[0-9;:]*m/;
sub cells {
  my $s = shift;
  my $wide = () = $s =~ /[\p{East_Asian_Width=W}\p{East_Asian_Width=F}]/g;
  my $none = () = $s =~ /[\p{Mn}\p{Me}\x{200b}-\x{200d}\x{fe0f}]/g;
  return length($s) + $wide - $none;
}

# Split lines into rows of the preview's width, carrying colours across.
sub fit {
  my @out;
  my $on = '';
  for my $line (@_) {
    $line =~ s/\e\][^\a\e]*(?:\a|\e\\)//g;           # links
    $line =~ s/\e(?!\[[0-9;:]*m)(?:\[[0-9;?]*[A-Za-z]|.)//g;
    $line =~ s/[\r\a]//g;
    (my $plain = $line) =~ s/$sgr//g;
    # Rules and gaps drawn for a wider window shrink before text wraps.
    my $over = cells($plain) - $cols;
    for my $run (qr/(\x{2500}{5,})/, qr/( {5,})/) {
      last if $over <= 0;
      $line =~ s{$run}{
        my $n = length $1; my $cut = $over < $n - 4 ? $over : $n - 4;
        $cut = 0 if $cut < 0; $over -= $cut; substr($1, 0, $n - $cut)}ge;
    }
    my ($row, $used) = ($on, 0);
    while ($line =~ /($sgr)|(.)/gs) {
      if (defined $1) {
        my $code = $1;
        $row .= $code;
        if ($code =~ /^\e\[0?m$/) { $on = '' }
        elsif ($code =~ /^\e\[0;/) { $on = $code }
        else { $on .= $code }
        next;
      }
      my $w = cells($2);
      if ($used + $w > $cols) {
        push @out, "$row\e[0m";
        ($row, $used) = ($on, 0);
      }
      $row .= $2;
      $used += $w;
    }
    push @out, "$row\e[0m";
  }
  return @out;
}

sub frame {
  my ($head, $screen) = split /^\x1e\n/m, decode('UTF-8', $_[0]), 2;
  my @head = fit(split /\n/, $head // '');
  my @screen = split /\n/, $screen // '';
  pop @screen while @screen && $screen[-1] =~ /^(?:$sgr|\s)*$/;
  push @head, "\e[2m" . "\x{2500}" x ($cols < 28 ? $cols : 28) . "\e[0m"
    if defined $screen;
  my @body = fit(@screen);
  my $room = $rows - @head;
  $room = 1 if $room < 1;
  @body = @body[-$room .. -1] if @body > $room;
  return encode('UTF-8', join "\n", @head, @body);
}

sub draw { syswrite STDOUT, "\e[2J\e[H$_[0]" or exit 0 }

my $last = '';
if (open my $in, '<', $file) { local $/; $last = <$in> // ''; draw($last) if length $last }
local $/ = "\f";
while (my $raw = <STDIN>) {
  my $whole = chomp $raw;
  next unless $raw =~ /\S/;
  my $now = frame($raw);
  next if $now eq $last;
  draw($now);
  $last = $now;
  next unless $whole;
  if (open my $out, '>', "$file.$$") {
    print $out $now;
    close $out;
    rename "$file.$$", $file;
  }
}
