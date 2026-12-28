#!/usr/bin/env perl
# Writes unicode/emoji.blood from emoji-sequences.txt and emoji-zwj-sequences.txt, which Unicode publishes in the
# emoji folder of each version. Take the version that unicode/tables.blood names:
#
#   perl tools/emoji.pl emoji-sequences.txt emoji-zwj-sequences.txt > unicode/emoji.blood
use strict;
use warnings;

# A number as in tools/unicode.pl.
sub num {
	my ($n, $out) = (shift, "");
	do {
		my $d = $n & 31;
		$n >>= 5;
		$d += 32 if $n;
		$out .= $d == 44 ? "~" : chr(48 + $d);
	} while $n;
	return $out;
}

my (%chars, %strings, $version);
while (<>) {
	$version = $1 if /^# Version: ([\d.]+)/;
	s/#.*//;
	my ($what, $name) = /^\s*([0-9A-F. ]+?)\s*;\s*(\w+)/ or next;
	if ($what =~ / /) {
		push @{ $strings{$name} }, [map { hex } split / /, $what];
	} else {
		my ($lo, $hi) = split /\.\./, $what;
		push @{ $chars{$name} }, hex($lo) .. hex($hi // $lo);
	}
}
die "no version" unless $version;

# The distances between the points where membership flips, starting outside at zero.
sub set {
	my ($last, $end, $out) = (0, -1, "");
	for my $c (sort { $a <=> $b } @_) {
		if ($c != $end) {
			$out .= num($end - $last) if $end >= 0;
			$last = $end if $end >= 0;
			$out .= num($c - $last);
			$last = $c;
		}
		$end = $c + 1;
	}
	return $end < 0 ? $out : $out . num($end - $last);
}

sub order {
	my ($x, $y) = @_;
	for my $i (0 .. $#$x) {
		return 1 if $i > $#$y;
		return $x->[$i] <=> $y->[$i] if $x->[$i] != $y->[$i];
	}
	return $#$x <=> $#$y;
}

# Each string is how many characters it shares with the start of the last one, how many follow, and those.
sub strings {
	my ($out, @last) = ("");
	for my $s (sort { order($a, $b) } @_) {
		my $same = 0;
		$same++ while $same < @last && $same < @$s && $last[$same] == $s->[$same];
		$out .= num($same) . num(@$s - $same) . join("", map { num($_) } @$s[$same .. $#$s]);
		@last = @$s;
	}
	return $out;
}

print "/// Unicode $version emoji sequences. \x60perl tools/emoji.pl\x60 writes this file.\nnamespace js\n";
print "\n/// The properties whose members may be several characters: the name, the members that are one character as\n";
print "/// [[decode_set]] reads them, and the others as [[decode_sequences]] does. \x60RGI_Emoji\x60 is all of them together.\n";
my @names = sort(keys %strings);
print "priv const SEQUENCES: [(str, str, str); " . @names . "] = [\n";
print "    (\"$_\", \"" . set(@{ $chars{$_} // [] }) . "\", \"" . strings(@{ $strings{$_} }) . "\")\n" for @names;
print "]\n";
