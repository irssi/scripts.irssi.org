# /AUTOAWAY <n> - Mark user away after <n> seconds of inactivity
# /AUTOAWAY -msg <text> - set a custom away message
# /AWAY - play nice with autoaway
# New, brighter, whiter version of my autoaway script. Actually works :)
# (c) 2000 Larry Daffner (vizzie@airmail.net)
#     You may freely use, modify and distribute this script, as long as
#      1) you leave this notice intact
#      2) you don't pretend my code is yours
#      3) you don't pretend your code is mine
#
# share and enjoy!
# original URL: http://www.flamingpackets.net/~vizzie/irssi/

# (c) 2026 Wojciech Nycz (inner.bushman@gmail.com)
# - added custom message and help entry 

# A simple script. /AUTOAWAY <n> will mark you as away automatically if
# you have not typed any commands in <n> seconds. (<n>=0 disables the feature)
# It will also automatically unmark you away the next time you type a command.
# Note that using the /away command will disable the autoaway mechanism, as
# well as the autoreturn. (when you unmark yourself, the autoaway wil
# restart again)
# /AUTOAWAY -msg <text> will set a custom autoaway message. Including $timeout
# in <text> will add the value of timeout to your message.

# Thanks to Adam Monsen for multiserver and config file fix

use strict;
use Irssi;
use Irssi::Irc;

use vars qw($VERSION %IRSSI);
$VERSION = "0.6";
%IRSSI = (
    authors => 'Larry "Vizzie" Daffner, Wojciech Nycz',
    contact => 'vizzie@airmail.net, inner.bushman@gmail.com',
    name => 'Automagic away setting',
    description => 'Automatically goes away after defined inactivity',
    license => 'BSD',
    url => 'https://github.com/irssi/scripts.irssi.org/blob/master/scripts/autoaway.pl',
    changed => '2026-12-27',
);

my ($timeout, $autoaway_to_tag, $autoaway_state);
$autoaway_state = 0;

sub print_message {
  my $message = Irssi::settings_get_str("autoaway_message");
  $message =~ s/%/%%/g;  # show % literally instead of as a color code
  Irssi::print("    away message: $message");
}

#
# /HELP AUTOAWAY - show the help text
#
sub print_help {
  Irssi::print("\n%9Syntax:%9\n");
  Irssi::print("AUTOAWAY [<seconds>] [-msg <text (\$timeout)>]");
  Irssi::print("\n%9Parameters:%9\n");
  Irssi::print("    seconds:   Inactivity timeout in seconds, 0 disables automatic /away.");
  Irssi::print("               Must come before -msg <text> to allow numbers in the message.");
  Irssi::print("    -msg:      Sets the custom autoaway message. Optional \$timeout in the message");
  Irssi::print("               is replaced by the current timeout value.");
  Irssi::print("               Default: autoaway after \$timeout seconds");
  Irssi::print("\n    If all parameters are ommited current configuration is shown.");

  Irssi::print("\n%9Description:%9\n");
  Irssi::print("    Automatically sets the user as /away after specified time in seconds.");
  Irssi::print("    Allows to set custom autoaway message, including optional value of \$timeout");
  Irssi::print("    variable.");

  Irssi::print("\n%9Examples:%9\n");
  Irssi::print("    /AUTOAWAY");
  Irssi::print("    /AUTOAWAY 600");
  Irssi::print("    /AUTOAWAY -msg I was away for \$timeout");
  Irssi::print("    /AUTOAWAY 1200 -msg Be back later!\n");
}

sub cmd_help {
  my ($data) = @_;

  if ($data =~ /^autoaway\s*$/i) {
    print_help();
    Irssi::signal_stop();  # don't let the built-in /help run too
  }
}

#
# /AUTOAWAY - set the autoaway timeout
#
sub cmd_autoaway {
  my ($data, $server, $channel) = @_;
  
  $data =~ s/^\s+|\s+$//g;

  # [<seconds>] [-msg [text]]: seconds go first, so the text may contain numbers
  my ($seconds, $msg_switch, $text) =
    $data =~ /^(?:([0-9]+)(?:\s+|$))?(?:(-msg)(?:\s+(.+))?)?$/;

  if (!defined($seconds) && !defined($msg_switch)) {
    Irssi::print("\n%9Current Autoaway settings:%9");
    if ($timeout) {
      Irssi::print("    timeout: $timeout seconds");
    } else {
      Irssi::print("    timeout: disabled");
    }
    print_message();
    Irssi::print("\nFor help type: /HELP AUTOAWAY");
    return 1;
  }

  if (defined($msg_switch)) {
    Irssi::settings_set_str("autoaway_message", $text) if defined($text);
    print_message();
    return 1 unless defined($seconds);
  }
  
  $timeout = $seconds;
  
  Irssi::settings_set_int("autoaway_timeout", $timeout);

  if ($timeout) {
    Irssi::print("autoaway timeout set to $timeout seconds");
  } else {
    Irssi::print("autoway disabled");
  }
  
  if (defined($autoaway_to_tag)) {
    Irssi::timeout_remove($autoaway_to_tag);
    $autoaway_to_tag = undef;
  }

  if ($timeout && $autoaway_state != 2) {  # no timer while manually away
    $autoaway_to_tag =
      Irssi::timeout_add($timeout*1000, "auto_timeout", "");
  }
}

#
# away = Set us away or back, within the autoaway system
sub cmd_away {
  my ($data, $server, $channel) = @_;

  return if $autoaway_state == 3;  # ignore the script's own /AWAY calls
  $data =~ s/^\s*(?:-(?:one|all)(?:\s+|$))*//i;  # flags aren't a message

  if ($data eq "") {
    $autoaway_state = 0;
    reset_timer();  # back again, restart the timer
  } else {
    if ($autoaway_state eq 0) {
      Irssi::timeout_remove($autoaway_to_tag);
      $autoaway_to_tag = undef;
      $autoaway_state = 2;
    }
  }
}

sub auto_timeout {
  my ($data, $server) = @_;

  # we're in the process.. don't touch anything.
  $autoaway_state = 3;
  my $message = Irssi::settings_get_str("autoaway_message");
  $message =~ s/\$timeout/$timeout/g;  # fill in the timeout
  foreach my $server (Irssi::servers()) {
      $server->command("/AWAY -one $message");
  }

  Irssi::timeout_remove($autoaway_to_tag);
  Irssi::command("OFF");

  $autoaway_state = 1;
}

sub reset_timer {
   if ($autoaway_state eq 1) {
     $autoaway_state = 3;
     foreach my $server (Irssi::servers()) {
         $server->command("/AWAY -one");
     }
     
     Irssi::command("ON");
     $autoaway_state = 0;
   } 
  if ($autoaway_state eq 0) {
    if (defined($autoaway_to_tag)) {
      Irssi::timeout_remove($autoaway_to_tag);
      $autoaway_to_tag = undef();
    }
    if ($timeout) {
      $autoaway_to_tag = Irssi::timeout_add($timeout*1000
					    , "auto_timeout", "");
    }
  }
}

Irssi::settings_add_int("misc", "autoaway_timeout", 0);
Irssi::settings_add_str("misc", "autoaway_message",
  'autoaway after $timeout seconds');

$timeout = Irssi::settings_get_int("autoaway_timeout");
reset_timer();

Irssi::command_bind('autoaway', 'cmd_autoaway');
Irssi::command_bind('away', 'cmd_away');
Irssi::command_bind('help', 'cmd_help');
Irssi::signal_add('send command', 'reset_timer');

# vim:set expandtab ts=2 sw=2:
