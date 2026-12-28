#!/usr/bin/env perl
# Writes builtins/locale_data.blood from the JSON form of CLDR, which Unicode publishes as npm packages. Unpack these
# side by side, each in a folder named after what follows "cldr-": core, dates-full, numbers-full, misc-full,
# units-full, cal-buddhist-full, cal-persian-full. Then run
#
#   perl tools/locales.pl FOLDER > builtins/locale_data.blood
#
# builtins/locale_text.blood explains the keys.
use strict;
use warnings;
use utf8;
use JSON::PP;
binmode STDOUT, ':utf8';

my $dir = shift or die "usage: locales.pl FOLDER\n";
my @languages = qw(
	ar bg bn ca cs da de el en es et fa fi fil fr he hi hr hu id it ja ko lt lv ms nb nl pl pt ro ru sk sl sr sv sw
	ta te th tr uk ur vi zh
);
my %known = map { $_ => 1 } @languages, 'no';

sub load {
	my $path = "$dir/" . shift;
	return undef unless -e $path;
	open my $f, '<:raw', $path or die "$path: $!";
	local $/;
	return decode_json(<$f>);
}

my $sup = 'core/supplemental';
my $parents = load("$sup/parentLocales.json")->{supplemental}{parentLocales}{parentLocale};
my @tags = grep { my ($l) = split /-/; $known{$l} && !/^(?:ms-Arab|en-Dsrt|en-Shaw|el-polyton|zh-Latn|ca-ES-valencia)/ } @{ load('core/availableLocales.json')->{availableLocales}{full} };
my %tag = map { $_ => 1 } @tags;

sub parent_of {
	my $t = shift;
	return undef if $t eq 'en';
	my $p = $parents->{$t};
	if (!$p) { ($p = $t) =~ s/-[^-]+$// or return undef; }
	return undef if $p eq 'root' || $p eq 'und';
	return $tag{$p} ? $p : parent_of($p);
}

# Categories of plurals, in one letter each. The pattern for all of them stands alone.
my %letter = (zero => 'z', one => 'o', two => 't', few => 'f', many => 'm', other => 'x');

sub clean {
	my $s = shift;
	$s =~ s/\{0\}/\@/g;
	die "a separator in a value: $s" if $s =~ /[\n;]/;
	return $s;
}

# The patterns PREFIX-count-CATEGORY of o, those equal to the last left out.
sub plurals {
	my ($o, $prefix) = @_;
	my $x = $o->{"$prefix-count-other"} // return undef;
	my $out = defined $o->{"$prefix-count-1"} ? '1' . clean($o->{"$prefix-count-1"}) . ';' : '';
	for my $c (qw(zero one two few many)) {
		my $v = $o->{"$prefix-count-$c"};
		$out .= $letter{$c} . clean($v) . ';' if defined $v && $v ne $x;
	}
	return $out . 'x' . clean($x);
}

sub list { return join '|', map { my $v = $_ // ''; die "a bar in $v" if $v =~ /\|/; $v } @_ }

my @months = 1 .. 12;
my @days = qw(sun mon tue wed thu fri sat);
my @periods = qw(midnight noon morning1 morning2 afternoon1 afternoon2 evening1 evening2 night1 night2);
my %width = (4 => 'wide', 3 => 'abbreviated', 5 => 'narrow');

sub calendar {
	my ($d, $c, $mark) = @_;
	for my $w (4, 3, 5) {
		my $m = $c->{months}{format}{ $width{$w} };
		$d->{"${mark}M$w"} = list(map { $m->{$_} } @months);
		$m = $c->{months}{'stand-alone'}{ $width{$w} };
		$d->{"${mark}L$w"} = list(map { $m->{$_} } @months);
		if (!$mark) {
			$m = $c->{days}{format}{ $width{$w} };
			$d->{"E$w"} = list(map { $m->{$_} } @days);
			$m = $c->{days}{'stand-alone'}{ $width{$w} };
			$d->{"c$w"} = list(map { $m->{$_} } @days);
			$m = $c->{dayPeriods}{format}{ $width{$w} };
			$d->{"B$w"} = list(map { $m->{$_} } @periods);
		}
	}
	my %era = (4 => 'eraNames', 3 => 'eraAbbr', 5 => 'eraNarrow');
	for my $w (4, 3, 5) {
		my $e = $c->{eras}{ $era{$w} };
		$d->{"${mark}G$w"} = list(map { $e->{$_} } sort { $a <=> $b } grep { /^\d+$/ } keys %$e);
	}
	$d->{a} = list(map { $c->{dayPeriods}{format}{abbreviated}{$_} } qw(am pm)) unless $mark;
	my @styles = qw(full long medium short);
	my $at = $c->{'dateTimeFormats-atTime'}{standard} // {};
	for my $i (0 .. 3) {
		for my $x ([ 'd', $c->{dateFormats} ], [ 't', $c->{timeFormats} ], [ 'h', { %{ $c->{dateTimeFormats} }, %$at } ]) {
			next if $mark && $x->[0] ne 'd';
			my $v = $x->[1]{ $styles[$i] };
			$v = $v->{_value} if ref $v;
			# The JSON has lost the space here, which the XML and ICU have.
			$v = $i == 3 ? "{1}\x{2009}{0}" : '{1} {0}' if $x->[0] eq 'h' && $v eq '{1}{0}';
			$d->{ $mark . $x->[0] . $i } = $v;
		}
	}
	my $k = $c->{dateTimeFormats}{availableFormats};
	for (keys %$k) {
		next if /-|[QwWZ]/;
		$d->{ $mark . 'k' . $_ } = $k->{$_};
	}
	my $a = $c->{dateTimeFormats}{appendItems};
	my %field = ('Era' => 'G', 'Year' => 'y', 'Month' => 'M', 'Day' => 'd', 'Day-Of-Week' => 'E', 'Hour' => 'H', 'Minute' => 'm', 'Second' => 's', 'Timezone' => 'z');
	for (keys %field) { $d->{ $mark . 'A' . $field{$_} } = $a->{$_} }
}

my @units = qw(
	acre bit byte celsius centimeter day degree fahrenheit fluid-ounce foot gallon gigabit gigabyte gram hectare hour inch kilobit
	kilobyte kilogram kilometer liter megabit megabyte meter microsecond mile mile-scandinavian milliliter millimeter millisecond
	minute month nanosecond ounce percent petabyte pound second stone terabit terabyte week yard year
);
my %unit = map { $_ => 1 } @units;
for my $a (@units) { for my $b (@units) { $unit{"$a-per-$b"} = 1 } }
my @world_money = qw(
	AUD BRL CAD CHF CNY CZK DKK EUR GBP HKD HUF ILS INR JPY KRW MXN NOK NZD PLN RUB SEK SGD TRY USD ZAR
);
my $money = load("$sup/currencyData.json")->{supplemental}{currencyData};
my %tender;
for my $r (values %{ $money->{region} }) {
	for my $e (@$r) { my ($c, $x) = %$e; $tender{$c} = 1 if !$x->{_to} && ($x->{_tender} // '') ne 'false' }
}

# Zones whose names every language has here, by the names CLDR gives groups of zones.
my @world_zones = qw(
	America_Eastern America_Central America_Mountain America_Pacific Europe_Western Europe_Central Europe_Eastern GMT India China Japan
	Africa_Southern Arabian Argentina Australia_Eastern Brasilia Gulf Hong_Kong Indochina Indonesia_Western Iran Israel Korea Moscow
	New_Zealand Pakistan Philippines Singapore
);

my $periods = load("$sup/dayPeriods.json")->{supplemental}{dayPeriodRuleSet};

sub hour_of { return int(substr shift, 0, 2) }

sub read_tag {
	my $t = shift;
	my (%dates, %numbers, %words, %zones);
	my $c = load("dates-full/main/$t/ca-gregorian.json")->{main}{$t}{dates}{calendars}{gregorian};
	calendar(\%dates, $c, '');
	my ($l) = split /-/, $t;
	if ($l eq 'th') { calendar(\%dates, load("cal-buddhist-full/main/$t/ca-buddhist.json")->{main}{$t}{dates}{calendars}{buddhist}, '~') }
	if ($l eq 'fa') { calendar(\%dates, load("cal-persian-full/main/$t/ca-persian.json")->{main}{$t}{dates}{calendars}{persian}, '~') }
	my $rules = $periods->{ $l eq 'no' ? 'nb' : $l } // {};
	my @r;
	for my $i (0 .. $#periods) {
		my $x = $rules->{ $periods[$i] } or next;
		push @r, defined $x->{_at} ? "$i\@" . hour_of($x->{_at}) : "$i:" . hour_of($x->{_from}) . '-' . hour_of($x->{_before});
	}
	$dates{b} = join ' ', @r;

	my $f = load("dates-full/main/$t/dateFields.json")->{main}{$t}{dates}{fields};
	for (['d', 'day'], ['H', 'hour'], ['m', 'minute'], ['s', 'second'], ['M', 'month']) { $dates{"N$_->[0]"} = $f->{ $_->[1] }{displayName} }
	for my $u (qw(year quarter month week day hour minute second)) {
		for my $s (['4', ''], ['3', '-short'], ['5', '-narrow']) {
			my $x = $f->{"$u$s->[1]"};
			my @v;
			for my $n (-2 .. 2) { push @v, $x->{"relative-type-$n"} // '' }
			for my $w ('past', 'future') { push @v, plurals($x->{"relativeTime-type-$w"}, 'relativeTimePattern') }
			$words{"R$s->[0]$u"} = list(@v);
		}
	}

	my $z = load("dates-full/main/$t/timeZoneNames.json")->{main}{$t}{dates}{timeZoneNames};
	$zones{g} = clean($z->{gmtFormat});
	$zones{h} = $z->{hourFormat} =~ s/;/|/r;
	$zones{r} = clean($z->{regionFormat});
	$zones{UTC} = ($z->{zone}{Etc}{UTC}{long}{standard} // '') . '|' . ($z->{zone}{Etc}{UTC}{short}{standard} // '');
	my @names = $l eq 'en' ? sort keys %{ $z->{metazone} } : @world_zones;
	for my $m (@names) {
		my $x = $z->{metazone}{$m} or next;
		my @v = map { my $w = $_; map { $x->{$w}{$_} // '' } qw(generic standard daylight) } qw(long short);
		# No name is written as three empty-set signs.
		s/\x{2205}\x{2205}\x{2205}// for @v;
		$zones{"m$m"} = list(@v) =~ s/\|+$//r if grep { length } @v;
	}
	{
		my $walk; $walk = sub {
			my ($o, $path) = @_;
			for my $k (sort keys %$o) {
				my $v = $o->{$k};
				next unless ref $v;
				if (exists $v->{exemplarCity} || exists $v->{long} || exists $v->{short}) {
					$zones{"c$path$k"} = $v->{exemplarCity} if $l eq 'en' && defined $v->{exemplarCity} && $v->{exemplarCity} ne ($k =~ tr/_/ /r);
					my @v = map { my $w = $_; map { $v->{$w}{$_} // '' } qw(generic standard daylight) } qw(long short);
					$zones{"n$path$k"} = list(@v) =~ s/\|+$//r if (grep { length } @v) && $k ne 'UTC';
				} else { $walk->($v, "$path$k/") }
			}
		};
		$walk->($z->{zone}, '');
	}

	my $n = load("numbers-full/main/$t/numbers.json")->{main}{$t}{numbers};
	my $own = $n->{defaultNumberingSystem};
	for my $s ('latn', $own) {
		my $p = $s eq 'latn' ? '' : "$s/";
		my $sy = $n->{"symbols-numberSystem-$s"} or next;
		my $cu = $n->{"currencyFormats-numberSystem-$s"};
		$numbers{"${p}%"} = $n->{"percentFormats-numberSystem-$s"}{standard};
		$numbers{"${p}s%"} = $sy->{percentSign};
		$numbers{"${p}sN"} = $sy->{nan};
		$numbers{"${p}sI"} = $sy->{infinity};
		$numbers{"${p}sE"} = $sy->{exponential};
		$numbers{"${p}c"} = $cu->{standard} =~ s/;/\t/r;
		$numbers{"${p}a"} = $cu->{accounting} =~ s/;/\t/r;
		$numbers{"${p}u"} = plurals($cu, 'unitPattern') =~ s/\{1\}/¤/gr;
		$numbers{"${p}p"} = $sy->{decimal} . '|' . ($sy->{currencyDecimal} // '') . '|' . $sy->{group} . '|' . ($sy->{currencyGroup} // '');
		my $de = $n->{"decimalFormats-numberSystem-$s"};
		for my $x (['Ks', $de->{short}{decimalFormat}], ['Kl', $de->{long}{decimalFormat}], ['Kc', $cu->{short}{standard}]) {
			next unless $x->[1];
			$numbers{"$p$x->[0]"} = join '|', map {
				my $q = '1' . '0' x $_;
				my $y = plurals({ map { $_ => ($x->[1]{$_} =~ s/;.*//r) } grep { !/alt/ } keys %{ $x->[1] } }, $q);
				$y;
			} 3 .. 14;
		}
	}
	my $cc = load("numbers-full/main/$t/currencies.json")->{main}{$t}{numbers}{currencies};
	my %named = map { $_ => 1 } $l eq 'en' ? keys %tender : @world_money;
	for my $x (sort keys %$cc) {
		next unless $tender{$x};
		my $y = $cc->{$x};
		my $sym = $y->{symbol} // $x;
		my $nar = $y->{'symbol-alt-narrow'} // $sym;
		$sym = '' if $sym eq $x;
		$nar = '' if $nar eq ($sym || $x);
		$numbers{"\$$x"} = "$sym|$nar" if length "$sym$nar";
		if ($named{$x}) {
			my %o = map { (/^displayName-(count-.*)/ ? ("n-$1" => $y->{$_}) : ()) } keys %$y;
			$o{'n-count-other'} //= $y->{displayName};
			$numbers{"n$x"} = plurals(\%o, 'n');
		}
	}

	my $un = load("units-full/main/$t/units.json")->{main}{$t}{units};
	for my $s (['4', 'long'], ['3', 'short'], ['5', 'narrow']) {
		my $o = $un->{ $s->[1] };
		$words{"U$s->[0]per"} = clean($o->{per}{compoundUnitPattern}) =~ s/\{1\}/#/r;
		for my $k (keys %$o) {
			(my $name = $k) =~ s/^[a-z]+-//;
			$name = $k if $k =~ /^fluid|^mile/;
			$name = 'fluid-ounce' if $k eq 'volume-fluid-ounce';
			$name = 'mile-scandinavian' if $k eq 'length-mile-scandinavian';
			next unless $unit{$name} && $k =~ /-/ && defined $o->{$k}{'unitPattern-count-other'};
			my $per = $o->{$k}{perUnitPattern};
			$words{"U$s->[0]$name"} = (defined $per ? clean($per) : '') . '|' . plurals($o->{$k}, 'unitPattern');
		}
	}

	my $lp = load("misc-full/main/$t/listPatterns.json")->{main}{$t}{listPatterns};
	for my $k (['a', 'standard'], ['o', 'or'], ['u', 'unit']) {
		for my $s (['4', ''], ['3', '-short'], ['5', '-narrow']) {
			my $x = $lp->{"listPattern-type-$k->[1]$s->[1]"};
			$words{"L$k->[0]$s->[0]"} = join '|', map { $x->{$_} =~ s/\{0\}/\@/r =~ s/\{1\}/#/r } qw(start middle end 2);
		}
	}
	return [ \%dates, \%numbers, \%words, \%zones ];
}

my %read;
sub all_of { my $t = shift; return $read{$t} //= read_tag($t) }

# What the reader looks for when no row above a locale has a key: see find_text in builtins/locale_text.blood.
sub other_key {
	my $k = shift;
	return "$1M$2" if $k =~ /^(~?)L([345])$/;
	return "E$1" if $k =~ /^c([345])$/;
	return "${1}3$2" if $k =~ /^(R|U|L[aou]|B)5(.*)$/;
	return "${1}4$2" if $k =~ /^(R|U|L[aou]|B)3(.*)$/;
	return undef;
}

my (%text, %same);

# The row of what most languages share, which every other one is under.
{
	my @count;
	for my $t (grep { !defined parent_of($_) } @tags) {
		my $x = all_of($t);
		for my $i (0 .. 2) { $count[$i]{$_}{ $x->[$i]{$_} }++ for grep { defined $x->[$i]{$_} } keys %{ $x->[$i] } }
	}
	my @root = ({}, {}, {}, {});
	for my $i (0 .. 2) {
		for my $k (keys %{ $count[$i] }) {
			my $v = $count[$i]{$k};
			my ($best) = sort { $v->{$b} <=> $v->{$a} || $a cmp $b } keys %$v;
			$root[$i]{$k} = $best if $v->{$best} > 2;
		}
	}
	$text{''} = \@root;
}

sub above { my $t = shift; return undef if $t eq ''; return parent_of($t) // '' }

# What the reader finds under key k of part i for locale t.
sub found {
	my ($t, $i, $k) = @_;
	while (defined $k) {
		for (my $a = $t; defined $a; $a = above($a)) {
			my $v = $text{$a} && $text{$a}[$i]{$k};
			return $v if defined $v;
		}
		$k = other_key($k);
	}
	return '';
}

sub depth { my $t = shift; return $t eq '' ? 0 : 1 + depth(above($t)) }

for my $t (sort { depth($a) <=> depth($b) || $a cmp $b } @tags) {
	my $mine = all_of($t);
	$text{$t} = [ {}, {}, {}, {} ];
	my $differs = !defined parent_of($t);
	for my $i (0 .. 3) {
		my %keys = map { $_ => 1 } keys %{ $mine->[$i] };
		for (my $a = above($t); defined $a; $a = above($a)) { $keys{$_} = 1 for keys %{ $text{$a}[$i] } }
		for my $k (sort { ($a =~ tr/4// <=> 0) * -1 <=> ($b =~ tr/4// <=> 0) * -1 || $a cmp $b } keys %keys) {
			my $v = $mine->[$i]{$k};
			$v = '' if !defined $v && defined other_key($k);
			$v //= '';
			die "$t $k: $v" if $v =~ /\n/;
			next if found($t, $i, $k) eq $v;
			$text{$t}[$i]{$k} = $v;
			$differs = 1;
		}
	}
	delete $text{$t} unless $differs;
}
for my $t (@tags) {
	my $mine = all_of($t);
	for my $i (0 .. 3) { for my $k (keys %{ $mine->[$i] }) { die "$t $k" if found($t, $i, $k) ne ($mine->[$i]{$k} // '') } }
}

# Tags with no text of their own belong to the nearest one that has some.
sub owner { my $t = shift; return $text{$t} ? $t : owner(above($t)) }
my %kids;
for my $t (@tags) { push @{ $kids{ owner($t) } }, $t unless $text{$t} }

# CLDR lists neither a locale that is just what its parent is, such as en-US, nor a tag that leaves out the usual script
# of its region, such as zh-TW.
{
	my $likely = load("$sup/likelySubtags.json")->{supplemental}{likelySubtags};
	my @more = grep { my ($l) = split /-/; $known{$l} && !$tag{$_} } @{ load('core/defaultContent.json')->{defaultContent} };
	my %owner = map { $_ => owner($_) } @tags;
	for my $t (sort { length $a <=> length $b } @more) {
		(my $p = $t) =~ s/-[^-]+$//;
		next unless $owner{$p};
		$owner{$t} = $owner{$p};
		push @{ $kids{ $owner{$t} } }, $t;
	}
	for my $t (sort keys %owner) {
		my ($l, $s, $r) = $t =~ /^(\w+)-(\w{4})-(\w+)$/ or next;
		next if $owner{"$l-$r"} || ($likely->{"$l-$r"} // $likely->{$l}) !~ /-$s-/;
		$owner{"$l-$r"} = $owner{$t};
		push @{ $kids{ $owner{$t} } }, "$l-$r";
	}
}

sub quoted {
	my $s = shift;
	return '""' if $s eq '';
	die 'a quote and a hash' if $s =~ /"#/;
	return "r#\"$s\"#";
}

my $rows = keys %text;
print <<"END";
/// Text for people in the languages that `Intl` knows, from CLDR 48. tools/locales.pl writes this file.
namespace js

priv const LOCALE_TEXTS: [LocaleText; $rows] = [
END
my @size = (0) x 4;
for my $t (sort keys %text) {
	my $x = [ map { my $d = $_; my $s = join '', map { "\n$_=$d->{$_}" } sort keys %$d; length $s ? "$s\n" : '' } @{ $text{$t} } ];
	$size[$_] += length(do { my $y = $x->[$_]; utf8::encode($y); $y }) for 0 .. 3;
	my $p = above($t);
	$p = defined $p ? owner($p) : '';
	my $k = join '', map { " $_" } sort @{ $kids{$t} // [] };
	print "    LocaleText { tag: \"$t\", under: \"$p\", same: \"$k", length $k ? ' ' : '', "\", dates: ", join(', ', quoted($x->[0]), "numbers: " . quoted($x->[1]), "words: " . quoted($x->[2]), "zones: " . quoted($x->[3])), " }\n";
}
print "]\n";

# Plurals.
# In the order ICU tries them, which counts only for powers of ten below zero.
sub conditions { my $r = shift; my @o; for my $c (qw(few many one two zero)) { my $v = $r->{"pluralRule-count-$c"} // next; $v =~ s/\s*\@.*//; push @o, "$letter{$c}$v" } return join ';', @o }
for my $x ([ 'PLURAL_RULES', 'plurals.json', 'cardinal', 'counts' ], [ 'ORDINAL_RULES', 'ordinals.json', 'ordinal', 'places' ]) {
	my $r = load("$sup/$x->[1]")->{supplemental}{"plurals-type-$x->[2]"};
	my %by;
	for (sort keys %$r) { next if $_ eq 'und'; my $c = conditions($r->{$_}); push @{ $by{$c} }, $_ if length $c }
	my $n = keys %by;
	print "\n/// The languages and the rules for each category of $x->[3], as CLDR writes them.\npriv const $x->[0]: [(str, str); $n] = [\n";
	print "    (\" @{ $by{$_} } \", \"$_\")\n" for sort { $by{$a}[0] cmp $by{$b}[0] } keys %by;
	print "]\n";
}
{
	my $r = load("$sup/pluralRanges.json")->{supplemental}{plurals};
	my %by;
	for (sort keys %$r) {
		my $x = $r->{$_};
		my $s = join ' ', map { /start-(\w+)-end-(\w+)/ ? "$letter{$1}$letter{$2}" . $letter{ $x->{$_} } : () } sort keys %$x;
		push @{ $by{$s} }, $_;
	}
	my $n = keys %by;
	print "\n/// The languages and, for each category a range starts and ends with, that of the range.\npriv const RANGE_PLURALS: [(str, str); $n] = [\n";
	print "    (\" @{ $by{$_} } \", \"$_\")\n" for sort { $by{$a}[0] cmp $by{$b}[0] } keys %by;
	print "]\n";
}
{
	my $r = load("$sup/timeData.json")->{supplemental}{timeData};
	my %h = map { tr/_/-/r => ($r->{$_}{_preferred} =~ /^h/ ? 1 : 0) } keys %$r;
	my @h = map { my ($a) = /-(\w+)$/; $h{$_} ? $_ : defined $a && $h{$a} ? "!$_" : () } sort keys %h;
	print "\n/// The regions, or languages with a region, that count hours up to twelve. A language marked ! does not where others do.\npriv const TWELVE_HOURS: str = \" @h \"\n";
}
{
	my $f = $money->{fractions};
	my (@o);
	for (sort keys %$f) { next if $_ eq 'DEFAULT'; my $d = $f->{$_}{_digits}; push @o, "$_$d" if $d != 2 }
	print "\n/// The currencies whose amounts have other than two decimals.\npriv const CENTS: str = \" @o \"\n";
	print "\n/// The currencies in use.\npriv const CURRENCIES: str = \"@{[ sort keys %tender ]}\"\n";
}

# Marks and digits, for every locale there is.
{
	my %up;
	for my $t (sort keys %$parents) { push @{ $up{ $parents->{$t} } }, $t if $parents->{$t} !~ /^(?:root|und)/ && ($t =~ s/-[^-]+$//r) ne $parents->{$t} }
	my %from = map { my $p = $_; map { $_ => $p } @{ $up{$p} } } keys %up;
	my $n = keys %up;
	print "\n/// Locales that take after another one than cutting off their region would say: the other, then those.\npriv const LOCALE_PARENTS: [(str, str); $n] = [\n";
	print "    (\"$_\", \" @{ $up{$_} } \")\n" for sort keys %up;
	print "]\n";

	my %own;    # The row for a locale, or for a numbering system and a locale.
	my @all = @{ load('core/availableLocales.json')->{availableLocales}{full} };
	my $row = sub {
		my ($t, $s, $n) = @_;
		my $y = $n->{"symbols-numberSystem-$s"} or return undef;
		my ($g) = $n->{"decimalFormats-numberSystem-$s"}{standard} =~ /,(#+),/;
		return join "\t", map { s/([^\x20-\x7e])/sprintf '\\u{%x}', ord $1/ger } $y->{minusSign}, $y->{plusSign}, $y->{decimal}, $y->{group}, $s, length($g // '###'), $n->{minimumGroupingDigits};
	};

	# What find_marks in builtins/locale.blood finds.
	my $find = sub {
		my ($t, $under) = @_;
		for (my $x = $t; defined $x; $x = $from{$x}) { return $own{"$under$x"} if $own{"$under$x"} }
		my @p = split /-/, $t;
		my @try = @p == 3 ? ("$p[0]-$p[2]", "$p[0]-$p[1]", $p[0]) : @p == 2 ? ($p[0]) : ();
		for (@try) { return $own{"$under$_"} if $own{"$under$_"} }
		return $under eq '' && $t ne 'und' ? $own{und} // '' : '';
	};
	for my $t (sort { ($b eq 'und') <=> ($a eq 'und') || ($from{$a} ? 1 : 0) <=> ($from{$b} ? 1 : 0) || ($a =~ tr/-//) <=> ($b =~ tr/-//) || $a cmp $b } @all) {
		my $n = load("numbers-full/main/$t/numbers.json")->{main}{$t}{numbers};
		my $d = $n->{defaultNumberingSystem};
		my $x = $row->($t, $d, $n);
		$own{$t} = $x if $find->($t, '') ne $x;
		for my $s ('latn', $n->{otherNumberingSystems}{native}) {
			next if $s eq $d;
			my $y = $row->($t, $s, $n) or next;
			$own{"$s/$t"} = $y if $find->($t, "$s/") ne $y;
		}
	}
	my %by;
	push @{ $by{ $own{$_} } }, $_ for sort keys %own;
	$n = keys %by;
	print "\n/// The marks around and between digits. A locale that is not here has those of its parent.\npriv const NUMBER_MARKS: [NumberMarks; $n] = [\n";
	for (sort { $by{$a}[0] cmp $by{$b}[0] } keys %by) {
		my @v = split /\t/;
		print "    NumberMarks { minus: \"$v[0]\", plus: \"$v[1]\", point: \"$v[2]\", comma: \"$v[3]\", system: \"$v[4]\", group: $v[5], lead: $v[6], locales: \" @{ $by{$_} } \" }\n";
	}
	print "]\n";

	my $d = load("$sup/numberingSystems.json")->{supplemental}{numberingSystems};
	my @z = map { [ $_, ord $d->{$_}{_digits} ] } grep { $d->{$_}{_type} eq 'numeric' && $_ ne 'hanidec' } sort keys %$d;
	$n = @z;
	print "\n/// The zero of each numbering system whose digits follow one another, which is all but hanidec.\npriv const DIGIT_ZEROS: [(str, u32); $n] = [\n";
	printf "    (\"%s\", 0x%x)\n", @$_ for @z;
	print "]\n";
}
print STDERR "rows $rows, dates $size[0], numbers $size[1], words $size[2], zones $size[3]\n";
