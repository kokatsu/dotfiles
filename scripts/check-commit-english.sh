#!/usr/bin/env bash
# Usage: check-commit-english.sh <commit-msg-file>
# English messages may mention Japanese (e.g. "commas after を and に"), so drop quoted
# spans and fail only when Japanese characters still outnumber English words. The
# subject and the body are scored apart so neither can carry the other.
set -euo pipefail

msg=$(git stripspace --strip-comments <"$1")
TRAILERS=$(git interpret-trailers --parse <<<"$msg") \
  perl -CS -Mutf8 -0ne '
  sub norm { my $l = shift; $l =~ s/^\s*([^:=\s]+)\s*[:=]\s*/$1: /; $l =~ s/\s+$//; $l }
  my $t = $ENV{TRAILERS} // "";
  utf8::decode($t);
  my %trailer = map { norm($_) => 1 } split /\n/, $t;
  my ($subject, $body) = split /\n/, $_, 2;
  my @paras = split /\n[ \t]*\n/, $body // "";
  if (%trailer && @paras) {
    $paras[-1] = join "\n", grep { !$trailer{norm($_)} } split /\n/, $paras[-1];
  }
  $body = join "\n\n", @paras;
  $subject =~ s/^\w+(\([^)]*\))?!?: //;
  for my $part ($subject, $body) {
    (my $text = $part) =~ s/`[^`]*`|"[^"]*"|「[^」]*」//g;
    my $j = () = $text =~ /[\p{Hiragana}\p{Katakana}\p{Han}]/g;
    my $w = () = $text =~ /\b[A-Za-z]{2,}\b/g;
    if ($j > $w) { print STDERR "Write the commit subject and body in English\n"; exit 1 }
  }
' <<<"$msg"
