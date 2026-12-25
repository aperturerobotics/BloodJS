#!/usr/bin/env perl
# Writes js/unicode/tables.blood from the Unicode database that ships with Perl:
#
#   perl tools/unicode.pl > js/unicode/tables.blood
use strict;
use warnings;
use Unicode::UCD qw(prop_invlist prop_invmap prop_aliases prop_value_aliases prop_values);

# A number is base 32 digits, least first. Each is a character from "0" up, plus 32 when more follow.
# "~" stands for the backslash.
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

# A set is the distances between the points where membership flips, starting outside at zero.
sub set {
	my ($last, $out) = (0, "");
	for my $x (@_) {
		$out .= num($x - $last);
		$last = $x;
	}
	return $out;
}

# The names ECMAScript spells otherwise than Perl, or does not have.
my %other = (Cntrl => "cntrl", Digit => "digit", Punct => "punct", Space => "space", WSpace => undef);

my @arms;
sub arm {
	my ($names, @list) = @_;
	my %seen;
	my @names;
	for my $n (@$names) {
		my ($head, $tail) = $n =~ /^(.*=)?(.*)$/;
		next if exists $other{$tail} && !defined $other{$tail};
		$n = ($head // "") . ($other{$tail} // $tail);
		push @names, $n unless $seen{$n}++;
	}
	return unless @names;
	push @arms, "        " . join(" | ", map { "\"$_\"" } @names) . " => \"" . set(@list) . "\"\n";
}

# General categories, also under gc= and General_Category=.
for my $v (sort(prop_values("General_Category"))) {
	my @names = grep { /^\w+$/ && $_ ne "L_" && $_ ne "L&" } prop_value_aliases("gc", $v);
	next unless @names;
	arm([map { ($_, "gc=$_", "General_Category=$_") } @names], prop_invlist("General_Category=$v"));
}
for my $v (sort(prop_values("Script"))) {
	my @names = prop_value_aliases("sc", $v);
	arm([map { ("sc=$_", "Script=$_") } @names], prop_invlist("Script=$v"));
	arm([map { ("scx=$_", "Script_Extensions=$_") } @names], prop_invlist("Script_Extensions=$v"));
}
my @binary = qw(ASCII ASCII_Hex_Digit Alphabetic Any Assigned Bidi_Control Bidi_Mirrored Case_Ignorable Cased
	Changes_When_Casefolded Changes_When_Casemapped Changes_When_Lowercased Changes_When_NFKC_Casefolded
	Changes_When_Titlecased Changes_When_Uppercased Dash Default_Ignorable_Code_Point Deprecated Diacritic Emoji
	Emoji_Component Emoji_Modifier Emoji_Modifier_Base Emoji_Presentation Extended_Pictographic Extender
	Grapheme_Base Grapheme_Extend Hex_Digit IDS_Binary_Operator IDS_Trinary_Operator ID_Continue ID_Start
	Ideographic Join_Control Logical_Order_Exception Lowercase Math Noncharacter_Code_Point Pattern_Syntax
	Pattern_White_Space Quotation_Mark Radical Regional_Indicator Sentence_Terminal Soft_Dotted
	Terminal_Punctuation Unified_Ideograph Uppercase Variation_Selector White_Space XID_Continue XID_Start);
for my $p (@binary) {
	my @list = $p eq "ASCII" ? (0, 128) : $p eq "Any" ? (0) : prop_invlist($p);
	if ($p eq "Assigned") {
		my @cn = prop_invlist("General_Category=Cn");
		@list = $cn[0] == 0 ? @cn[1 .. $#cn] : (0, @cn);
	}
	my @names = $p =~ /^(ASCII|Any|Assigned)$/ ? ($p) : grep { /^\w+$/ } prop_aliases($p);
	die "no $p" unless @list;
	arm(\@names, @list);
}

# Every character with a mapping in map $name, as [from, to].
sub mapped {
	my ($name) = @_;
	my ($starts, $maps, $format, $default) = prop_invmap($name);
	my @out;
	for my $i (0 .. $#$starts) {
		my $to = $maps->[$i];
		next if !ref($to) && ($to eq "0" || $to eq $default);
		my $end = $i < $#$starts ? $starts->[ $i + 1 ] - 1 : 0x10ffff;
		for my $c ($starts->[$i] .. $end) {
			push @out, [$c, ref($to) ? [@$to] : $to + $c - $starts->[$i]];
		}
	}
	return @out;
}

# Runs of characters whose images are at one distance: start, length and image of the first.
sub runs {
	my @runs;
	for my $m (@_) {
		my ($c, $to) = @$m;
		my $r = $runs[-1];
		if ($r && $r->[0] + $r->[1] == $c && $r->[2] + $r->[1] == $to) { $r->[1]++ } else { push @runs, [$c, 1, $to] }
	}
	return @runs;
}

sub table {
	my ($doc, $name, @runs) = @_;
	print "\n$doc\npriv const $name: [u64; " . scalar(@runs) . "] = [\n";
	while (my @row = splice(@runs, 0, 6)) {
		print "    " . join(", ", map { sprintf("0x%x", $_->[0] << 42 | $_->[1] << 21 | $_->[2]) } @row) . ",\n";
	}
	print "]\n";
}

my @upper = mapped("Uppercase_Mapping");
my %special = map { ref($_->[1]) ? ($_->[0] => $_->[1]) : () } @upper;

print "/// Unicode " . Unicode::UCD::UnicodeVersion() . " tables. \x60perl tools/unicode.pl\x60 writes this file.\nnamespace js\n";
print "\n/// The set of characters with property \x60name\x60, for [[decode_set]].\npriv fn property_data(name: str) -> Option<str> {\n    .Some(match name {\n";
print @arms;
print "        _ => return .None\n    })\n}\n";

table("/// Simple case folding: from the top, 22 bits of a run's start, 21 of its length and 21 of its first image.",
	"FOLDS", runs(grep { $_->[1] != $_->[0] } mapped("Simple_Case_Folding")));
table("/// How a pattern without the \x60u\x60 flag drops case: the uppercase of a unit when that is one unit, as [[FOLDS]].",
	"UNIT_FOLDS", runs(grep { !ref($_->[1]) && $_->[1] < 0x10000 && $_->[0] < 0x10000 && !($_->[0] > 127 && $_->[1] < 128) } @upper));

sub strings {
	my ($doc, $name, %map) = @_;
	my ($last, $out) = (0, "");
	for my $c (sort { $a <=> $b } keys %map) {
		$out .= num($c - $last) . num(scalar(@{ $map{$c} })) . join("", map { num($_) } @{ $map{$c} });
		$last = $c;
	}
	print "\n$doc\npriv const $name: str = \"$out\"\n";
}

strings("/// Characters whose uppercase is several: the distance from the last one, a count, and the uppercase.", "UPPER_STRINGS", %special);

my %canonical;
my %compat;
{
	my ($starts, $maps, $format, $default) = prop_invmap("Decomposition_Mapping");
	my ($ts, $tm) = prop_invmap("Decomposition_Type");
	my $type = sub {
		my $c = shift;
		my ($lo, $hi) = (0, scalar(@$ts));
		while ($hi - $lo > 1) { my $mid = int(($lo + $hi) / 2); if ($ts->[$mid] <= $c) { $lo = $mid } else { $hi = $mid } }
		return $tm->[$lo];
	};
	for my $i (0 .. $#$starts) {
		my $to = $maps->[$i];
		next if !ref($to) && ($to eq "0" || $to eq $default || $to =~ /hangul/i);
		my $end = $i < $#$starts ? $starts->[ $i + 1 ] - 1 : 0x10ffff;
		for my $c ($starts->[$i] .. $end) {
			my $m = ref($to) ? [@$to] : [$to + $c - $starts->[$i]];
			if ($type->($c) =~ /^(Can|Canonical)$/) { $canonical{$c} = $m } else { $compat{$c} = $m }
		}
	}
}
strings("/// Canonical decompositions of one step, as [[UPPER_STRINGS]].", "CANONICAL", %canonical);
strings("/// Compatibility decompositions of one step.", "COMPATIBLE", %compat);
print "\n/// The characters composition never makes, for [[decode_set]].\npriv const NOT_COMPOSED: str = \"" . set(prop_invlist("Full_Composition_Exclusion")) . "\"\n";

my ($starts, $maps) = prop_invmap("Canonical_Combining_Class");
my ($last, $ccc) = (0, "");
for my $i (0 .. $#$starts) {
	next if $maps->[$i] eq "0" || $maps->[$i] eq "Not_Reordered";
	my $end = $i < $#$starts ? $starts->[ $i + 1 ] : 0x110000;
	my $class = $maps->[$i] =~ /^\d+$/ ? $maps->[$i] : (grep { /^\d+$/ } prop_value_aliases("ccc", $maps->[$i]))[0];
	die "no class for $maps->[$i]" unless defined $class;
	$ccc .= num($starts->[$i] - $last) . num($end - $starts->[$i]) . num($class);
	$last = $end;
}
print "\n/// Runs with a combining class: the distance from the last run, a length, and the class.\npriv const COMBINING: str = \"$ccc\"\n";
