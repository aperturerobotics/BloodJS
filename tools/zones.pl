#!/usr/bin/env perl
# Writes builtins/zone_data.blood from a folder of compiled time zones, as tzdata installs them, with its tzdata.zi, and
# from the folder of CLDR packages that tools/locales.pl reads, which needs bcp47 and localenames-full too:
#
#   perl tools/zones.pl /usr/share/zoneinfo FOLDER > builtins/zone_data.blood
#
# builtins/zones.blood explains the form.
use strict;
use warnings;
use utf8;
use JSON::PP;
binmode STDOUT, ':utf8';

my ($zoneinfo, $cldr) = @ARGV;
die "usage: zones.pl ZONEINFO FOLDER\n" unless defined $cldr;

sub load {
	open my $f, '<:raw', "$cldr/$_[0]" or die "$_[0]: $!";
	local $/;
	return decode_json(<$f>);
}

# A number as in tools/unicode.pl.
sub num {
	my ($n, $out) = (shift, "");
	do {
		my $d = $n % 32;
		$n = int($n / 32);
		$d += 32 if $n;
		$out .= $d == 44 ? "~" : chr(48 + $d);
	} while $n;
	return $out;
}

my ($version, %zone, %link);
open my $zi, '<', "$zoneinfo/tzdata.zi" or die "tzdata.zi: $!";
while (<$zi>) {
	$version //= $1 if /^# version (\S+)/;
	$zone{$1} = 1 if /^Z (\S+)/;
	$link{$2} = $1 if /^L (\S+) (\S+)/;
}
delete @zone{ grep { /^Etc\/|^Factory$/ } keys %zone };

sub days_of { my ($y, $m, $d) = @_; $y-- if $m <= 2; my $e = POSIX_floor($y / 400); my $o = $y - $e * 400; my $n = int((153 * (($m + 9) % 12) + 2) / 5) + $d - 1; return $e * 146097 + $o * 365 + int($o / 4) - int($o / 100) + $n - 719468 }
sub POSIX_floor { my $x = shift; my $i = int $x; return $i > $x ? $i - 1 : $i }
sub year_of { my $t = shift; return (gmtime $t)[5] + 1900 }

sub seconds { my $s = shift; my $sign = $s =~ s/^-// ? -1 : 1; $s =~ s/^\+//; my ($h, $m, $x) = split /:/, $s; return $sign * ($h * 3600 + ($m // 0) * 60 + ($x // 0)) }

# The rule in the footer: the usual offset, that of summer, and when each starts, as month, week, weekday and seconds.
sub footer {
	my $s = shift;
	my $name = qr/<[^>]*>|[A-Za-z]+/;
	$s =~ /^$name([-+0-9:]+)(?:$name([-+0-9:]*),M(\d+)\.(\d)\.(\d)(?:\/([-+0-9:]+))?,M(\d+)\.(\d)\.(\d)(?:\/([-+0-9:]+))?)?$/ or die "footer $s";
	my $std = -seconds($1);
	return [$std] unless defined $3;
	my $dst = length $2 ? -seconds($2) : $std + 3600;
	return [ $std, $dst, $3, $4, $5, seconds($6 // '2'), $7, $8, $9, seconds($10 // '2') ];
}

sub start_of {
	my ($y, $m, $w, $d, $at) = @_;
	my $first = days_of($y, $m, 1);
	my $day = $first + ($d - ($first + 4) % 7) % 7 + 7 * ($w - 1);
	my $next = $m == 12 ? days_of($y + 1, 1, 1) : days_of($y, $m + 1, 1);
	$day -= 7 while $day >= $next;
	return $day * 86400 + $at;
}

sub by_rule {
	my ($f, $t) = @_;
	return "$f->[0]/0" if @$f == 1;
	my $y = year_of($t + $f->[0]);
	my $on = start_of($y, @$f[ 2 .. 5 ]) - $f->[0];
	my $off = start_of($y, @$f[ 6 .. 9 ]) - $f->[1];
	my $dst = $on < $off ? $t >= $on && $t < $off : $t >= $on || $t < $off;
	return $dst ? "$f->[1]/1" : "$f->[0]/0";
}

my %history;
for my $z (sort keys %zone) {
	open my $h, '<:raw', "$zoneinfo/$z" or die "$z: $!";
	my $b = do { local $/; <$h> };
	my ($iu, $is, $lc, $tc, $ty, $ch) = unpack 'x20 N6', $b;
	my $o = 44 + $tc * 5 + $ty * 6 + $ch + $lc * 8 + $is + $iu;
	($iu, $is, $lc, $tc, $ty, $ch) = unpack 'x20 N6', substr $b, $o;
	$o += 44;
	my @t = unpack "q>$tc", substr $b, $o;
	$o += 8 * $tc;
	my @i = unpack "C$tc", substr $b, $o;
	$o += $tc;
	my @type = map { my ($off, $d) = unpack 'l> C', substr $b, $o + 6 * $_; [ $off, $d ] } 0 .. $ty - 1;
	$o += 6 * $ty + $ch + 12 * $lc + $is + $iu;
	(my $foot = substr $b, $o) =~ s/\n//g;
	my $f = footer($foot);

	# The offset from the start, then from each change.
	my @s = ([ -1e18, @{ $type[0] } ]);
	for (0 .. $#t) { push @s, [ $t[$_], @{ $type[ $i[$_] ] } ] if $t[$_] > -1e12 }

	# Ireland and a few others write winter as summer time that goes back. Names of zones go by the clock instead.
	for my $k (1 .. $#s) {
		next unless $s[$k][2] && $s[$k][1] < $s[ $k - 1 ][1];
		$s[$k][3] = 0;
		for my $n ($k - 1, $k + 1) {
			next if $n > $#s || $s[$n][2];
			my $end = $n < $#s ? $s[ $n + 1 ][0] : $s[$n][0] + 200 * 86400;
			$s[$n][3] = 1 if $end - $s[$n][0] < 300 * 86400;
		}
	}
	for (@s) { $_->[2] = $_->[3] if defined $_->[3] }
	if (@$f > 1 && $f->[1] < $f->[0]) { @$f = @$f[ 1, 0, 6 .. 9, 2 .. 5 ] }

	# Changes that alter nothing go, and at the end those the rule gives.
	my @k = ($s[0]);
	my @gone;
	for (@s[ 1 .. $#s ]) { push @k, $_ unless $_->[1] == $k[-1][1] && $_->[2] == $k[-1][2] }
	my $holds = sub {
		my ($t, $off, $d) = @{ $k[-1] };
		return @$f == 1 && by_rule($f, 0) eq "$off/$d" if @$f == 1 || @k == 1;
		for (my $x = $t; $x <= (@gone ? $gone[0][0] - 1 : $t); $x += 86400) { return 0 if by_rule($f, $x) ne "$off/$d" }
		return 1;
	};
	while (@k > 1 && $holds->() && by_rule($f, $k[-1][0] - 1) eq "$k[-2][1]/$k[-2][2]") { unshift @gone, pop @k }
	push @k, shift @gone while @gone && !$holds->();
	my (%seen, @kinds);
	for (@k) { my $x = "$_->[1]/$_->[2]"; $seen{$x} //= do { push @kinds, $x; $#kinds } }
	my $body = '';
	my $last = -10_000_000_000;
	for (@k[ 1 .. $#k ]) {
		my $d = $_->[0] - $last;
		$last = $_->[0];
		$body .= chr(97 + $seen{"$_->[1]/$_->[2]"}) . num($d % 900 ? $d * 2 + 1 : $d / 900 * 2);
	}
	die "$z has too many kinds" if @kinds > 26;
	my $kinds = join ' ', map { my ($a, $d) = split m{/}; ($d ? '*' : '') . $a } @kinds;
	$history{$z} = "$kinds;$body;" . join ' ', @$f;
}

# The names CLDR gives groups of zones, and when a zone belonged to each.
my %alias;
my %code;
{
	my $k = load('bcp47/bcp47/timezone.json')->{keyword}{u}{tz};
	for my $c (keys %$k) {
		next unless ref $k->{$c} && $k->{$c}{_alias};
		my @a = split ' ', $k->{$c}{_alias};
		for (@a) { $alias{$_} = \@a; $code{$_} = $c }
	}
}
my %meta;
{
	my $walk; $walk = sub { my ($o, $p) = @_; for (keys %$o) { if (ref $o->{$_} eq 'ARRAY') { $meta{"$p$_"} = $o->{$_} } else { $walk->($o->{$_}, "$p$_/") } } };
	$walk->(load('core/supplemental/metaZones.json')->{supplemental}{metaZones}{metazoneInfo}{timezone}, '');
}
my (%group, @groups);
sub minutes { my $s = shift; $s =~ /^(\d+)-(\d+)-(\d+)(?: (\d+):(\d+))?/ or die $s; return days_of($1, $2, $3) * 1440 + ($4 // 0) * 60 + ($5 // 0) }
sub same_as { my $z = shift; my @a = ($z, @{ $alias{$z} // [] }, grep { $link{$_} eq $z } sort keys %link); push @a, map { @{ $alias{$_} // [] } } @a; return @a }
sub groups_of {
	my $z = shift;
	my ($m) = grep { defined } map { $meta{$_} } same_as($z);
	my ($out, $end) = ('', undef);
	for my $x (map { $_->{usesMetazone} } @{ $m // [] }) {
		my $from = defined $x->{_from} ? minutes($x->{_from}) : undef;
		$out .= ' -@' . $end if defined $end && $end != ($from // $end);
		my $i = $group{ $x->{_mzone} } //= do { push @groups, $x->{_mzone}; $#groups };
		$out .= " $i" . (defined $from ? "\@$from" : '');
		$end = defined $x->{_to} ? minutes($x->{_to}) : undef;
	}
	$out .= ' -@' . $end if defined $end;
	return $out =~ s/^ //r;
}

# What English calls the place of each zone where that is not the end of its name: its country, if that has no other.
my %place;
{
	my $names = load('localenames-full/main/en/territories.json')->{main}{en}{localeDisplayNames}{territories};
	my $primary = load('core/supplemental/primaryZones.json')->{supplemental}{primaryZones};
	my $z = load('dates-full/main/en/timeZoneNames.json')->{main}{en}{dates}{timeZoneNames}{zone};
	my %count;
	for my $c (keys %{ load('bcp47/bcp47/timezone.json')->{keyword}{u}{tz} }) { $count{ uc substr $c, 0, 2 }++ if length $c == 5 }
	for my $n (keys %zone) {
		my $c = $code{$n} // next;
		my $r = uc substr $c, 0, 2;
		my ($main) = grep { defined $primary->{$r} && $_ eq $primary->{$r} } same_as($n);
		if (length $c == 5 && defined $names->{$r} && ($count{$r} == 1 || $main)) { $place{$n} = $names->{"$r-alt-short"} && $r ne 'HK' && $r ne 'MO' && $r ne 'PS' ? $names->{$r} : $names->{$r}; next }
		for my $a (same_as($n)) {
			my $o = $z;
			for (split m{/}, $a) { $o = ref $o ? $o->{$_} : undef }
			if (ref $o && defined $o->{exemplarCity}) { $place{$n} = $o->{exemplarCity}; last }
		}
		my $end = (split m{/}, $n)[-1] =~ tr/_/ /r;
		delete $place{$n} if defined $place{$n} && $place{$n} eq $end;
	}
}

my $n = keys %zone;
print <<"END";
/// The offsets of every time zone and when they changed, from tzdata $version, and what CLDR 48 calls the zones.
/// tools/zones.pl writes this file.
namespace js

priv const ZONES: [ZoneData; $n] = [
END
for my $z (sort keys %zone) {
	my $also = join '', map { " $_" } sort grep { $link{$_} eq $z } keys %link;
	$also .= ' ' if length $also;
	print "    ZoneData { name: \"$z\", also: \"$also\", place: \"@{[ $place{$z} // '' ]}\", groups: \"@{[ groups_of($z) ]}\", history: r\"$history{$z}\" }\n";
}
print "]\n\n/// The names of the groups in `ZoneData.groups`, by number.\npriv const ZONE_GROUPS: [str; @{[ scalar @groups ]}] = [\n";
print '    ', join(', ', map { "\"$_\"" } splice @groups, 0, 6), "\n" while @groups;
print "]\n";
