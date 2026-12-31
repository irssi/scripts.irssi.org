use strict;
use warnings;

use Encode ();
use HTTP::Tiny;
use Irssi;
use JSON::PP qw(decode_json encode_json);
use POSIX ();

our $VERSION = '1.3';
our %IRSSI = (
    authors     => 'Automatio',
    contact     => 'support@automatio.ai',
    name        => 'automatio',
    description => 'Ask the Automatio AI agent, search the web or read a page. Answers are only shown to you.',
    license     => 'MIT',
    url         => 'https://github.com/automatio-co/automatio-irc',
    changed     => '2026-12-31',
);

# Usage
#   /set automatio_key <key>   (make one at https://automatio.ai/integrations?tab=api-keys)
#   or start irssi with AUTOMATIO_API_KEY set, so the key is not saved in the config
#   /automatio <task>
#   /automatio search <words>
#   /automatio read <address>
# Calls use the credits of your Automatio account.
# Needs IO::Socket::SSL for https.

my $API       = 'https://automatio.ai/api/v1';
my $MAX_CHARS = 6000;
my %running;

# Text is characters inside this script. irssi gives and takes bytes in term_charset,
# the API and the pipe from the child speak UTF-8. irssi knows some charset names that
# Encode does not, so UTF-8 is the fallback. Looked up once, when the script loads.
# A Perl without even that cannot run this script, so it does not load there.
my $TERM = Encode::find_encoding(Irssi::settings_get_str('term_charset'))
    || Encode::find_encoding('UTF-8')
    or die "automatio: not loaded. Perl's Encode knows neither your term_charset nor UTF-8.\n";

sub show {
    my ($text) = @_;
    $text = substr($text, 0, $MAX_CHARS);
    # No control characters and no irssi format codes from the answer.
    $text =~ s/[\x00-\x08\x0b-\x1f\x7f-\x9f]//g;
    $text =~ s/\t/ /g;
    $text =~ s/%/%%/g;
    for my $line (split /\n/, $text) {
        Irssi::print($TERM->encode("automatio: $line"), Irssi::MSGLEVEL_CLIENTCRAP());
    }
}

sub call {
    my ($key, $method, $path, $body) = @_;
    # No redirects, so the key goes to Automatio only.
    my $http = HTTP::Tiny->new(timeout => 120, verify_SSL => 1, max_redirect => 0);
    my %options = (headers => { Authorization => "Bearer $key", 'Content-Type' => 'application/json' });
    $options{content} = encode_json($body) if $body;
    my $res = $http->request($method, $API . $path, \%options);
    my $answer = eval { decode_json($res->{content}) };
    die 'Could not reach Automatio. ' . Encode::decode('UTF-8', $res->{content}) . "\n"
        if $res->{status} == 599;
    die "Automatio ($res->{status}): unexpected answer.\n" unless ref $answer eq 'HASH';
    die 'Automatio (' . $res->{status} . '): ' . ($answer->{error} || 'The call was refused.') . "\n"
        if !$res->{success} || (exists $answer->{success} && !$answer->{success});
    return $answer;
}

# Runs in the child process, so irssi never waits.
sub work {
    my ($key, $word, $rest) = @_;
    if ($word eq 'search') {
        my $data = call($key, 'POST', '/tools/web_search', { query => $rest })->{data} || {};
        my @results = @{ $data->{results} || [] };
        @results = @results[0 .. 7] if @results > 8;
        return @results ? join("\n", map { "$_->{title}\n  $_->{url}" } @results) : 'No results.';
    }
    if ($word eq 'read') {
        my $data = call($key, 'POST', '/tools/web_read_url', { url => $rest })->{data} || {};
        return ($data->{title} || '') . "\n" . ($data->{content} || '');
    }
    my $id = call($key, 'POST', '/agent',
        { goal => $rest, idempotencyKey => 'irssi-' . time() . "-$$-" . int(rand(1e9)) })->{jobId} || '';
    $id =~ s/[^A-Za-z0-9_-]//g;
    for (1 .. 120) {
        sleep 5;
        my $task   = call($key, 'GET', "/agent/$id");
        my $status = $task->{status} || '';
        next if $status eq 'running';
        return $task->{result} || 'Done, with no text.' if $status eq 'completed';
        return 'The agent needs an answer. Open your chats at automatio.ai.' if $status eq 'awaiting_input';
        return "The task $status. " . ($task->{result} || '');
    }
    return 'Still running. Look in your chats at automatio.ai.';
}

sub read_child {
    my ($id) = @{ $_[0] };
    my $job = $running{$id} or return;
    my $bytes = sysread($job->{fh}, my $chunk, 65536);
    if ($bytes) {
        $job->{out} .= $chunk;
        return;
    }
    Irssi::input_remove($job->{tag});
    close $job->{fh};
    delete $running{$id};
    my $out = Encode::decode('UTF-8', $job->{out});
    show(length $out ? $out : 'No answer.');
}

sub cmd_automatio {
    my ($args) = @_;
    $args = $TERM->decode($args);
    $args =~ s/^\s+|\s+$//g;
    return show('Usage: /automatio <task> | search <words> | read <address>') unless length $args;

    my $key = Irssi::settings_get_str('automatio_key') || $ENV{AUTOMATIO_API_KEY} || '';
    $key =~ s/\s//g;
    return show("No key. Make one at https://automatio.ai/integrations?tab=api-keys\n"
            . 'then run: /set automatio_key <key>') unless $key;

    my ($word, $rest) = $args =~ /^(search|read)\s+(.+)$/s ? ($1, $2) : ('task', $args);

    pipe(my $reader, my $writer) or return show("Could not start: $!");
    my $pid = fork();
    return show("Could not start: $!") unless defined $pid;
    if (!$pid) {
        close $reader;
        my $out = eval { work($key, $word, $rest) };
        $out = $@ unless defined $out;
        print {$writer} Encode::encode('UTF-8', $out);
        close $writer;
        POSIX::_exit(0);
    }
    close $writer;
    Irssi::pidwait_add($pid);
    my $id = fileno($reader);
    $running{$id} = { fh => $reader, out => '' };
    $running{$id}{tag} = Irssi::input_add($id, Irssi::INPUT_READ(), \&read_child, [$id]);
    show(($word eq 'search' ? 'Searching' : $word eq 'read' ? 'Reading' : 'Working on') . ": $rest");
}

Irssi::settings_add_str('automatio', 'automatio_key', '');
Irssi::command_bind('automatio', \&cmd_automatio);
