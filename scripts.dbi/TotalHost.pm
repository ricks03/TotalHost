#!/usr/bin/perl
# Formerly a RallyPt File
# TotalHost.pm
# Core Library for TotalHost
# Rick Steeves th@corwyn.net
# 120209

#     Copyright (C) 2012 Rick Steeves
# 
#     This file is part of TotalHost, a Stars! hosting utility.
#     TotalHost is free software: you can redistribute it and/or modify
#     it under the terms of the GNU General Public License as published by
#     the Free Software Foundation, either version 3 of the License, or
#     (at your option) any later version.
# 
#     This program is distributed in the hope that it will be useful,
#     but WITHOUT ANY WARRANTY; without even the implied warranty of
#     MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#     GNU General Public License for more details.
# 
#     You should have received a copy of the GNU General Public License
#     along with this program.  If not, see <http://www.gnu.org/licenses/>.

package TotalHost;
our $VERSION = '1.00';  # Use a floating-point string for version numbers
use Net::SMTP; # requires libcrypto-1_1_.dll
use CGI qw(:standard);
use CGI::Session qw/-ip-match/;
use DBI;
use DateTime;
use DateTime::TimeZone;
use Fcntl qw(:flock);  # For file lock checking
use Digest::SHA1 ();   # For random_token. Empty list so nothing is imported into TotalHost
do 'config.pl';
use StarStat; # eval'd at compile time
use StarsBlock; # eval'd at compile time

# if (!defined($secret_key) || $secret_key eq '' || $secret_key eq 'secret_key') {
#   die "config.pl: \$secret_key is not set. Change it from the default before running TotalHost.\n";
# }
                                           
CGI::Session->name('TotalHost');

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT = qw( 
	print_header
	DB_Open DB_Close DB_Call 
	Mail_Open Mail_Close Mail_Send MailAttach
	Email_List Email_Turns Load_EmailAddresses
	GetTime CheckTime GetTimeString LogOut
	validate
	show_html show_notes
	html_top html_head html_banner
	html_left html_right html_bottom
	html_meta html_title html_menu html_footer
	clean_old_sessions get_cookie print_cookie print_redirect 
	checkbox checknull checkboxnull checkboxes fixdate
	SubmitTime
	UpdateLastTurn UpdateNextTurn FixNextTurnDST DailyTurnTime GenerateTurn clean_name
	rp_list_games list_games LoadGamesInProgress
	Make_CHK Read_CHK Valid_CHK Eval_CHKLine Game_Version
  Turns_Missing
	Game_Backup MergeFiles
	clean 
	DaysToAdd ValidTurnTime ValidFreq CheckHolidays LoadHolidays ShowHolidays
  show_race_block
  process_fix process_game_status
  lwp_head check_internet get_internet_down_count internet_log_status clear_internet_log
  call_system  get_user
  create_graph print_legend
  show_schedule
  player_status_label
  valid_gamefile random_token html_escape
  cross_site_request

);
#has_merged

# Remarked out functions: FileData FixTime MakeGameStatus checkboxes checkboxnull
#  showCategory
# clean_filename

# Print header information
sub print_header {
# @_ is the special PERL statement for command line argument items	
#	if (!defined(@_)) { print "Content-type: text/html\n\n"; }
	if (!(@_)) { print "Content-type: text/html\n\n"; }
	else {	print "Location: @_\n\n"; }
}

sub DB_Open {
  my ($dsn) = @_;
  my $dbh = DBI->connect($dsn, $DB_USER, $DB_PASSWORD, {
      RaiseError => 0, # handle errors manually
      PrintError => 0, # don't automatically print errors
      AutoCommit => 1, # auto-commit enabled by default
  });

  if (!$dbh) {
      my $error = "Database: Error connecting to $dsn: " . DBI->errstr;
      &LogOut(0, $error, $ErrorLog);
      return undef;
  } else {
      return $dbh;
  }
}

sub DB_Close {
  my ($dbh) = @_;
  #  my ($dbh, $sth) = @_;
  #if (defined $sth) { $sth->finish(); }
  $dbh->disconnect();
}

sub DB_Call {
  # With bind_params, I can use placeholders in the SQL. If there are no placeholders it will just work. 
  # The bind parameters need to be in order. The SQL needs to replace the value with a ?
  # and the call updated to, for example, 
  #&DB_Call($db, $sql, $update, $GameFile, $UserFile, $PlayerID);
  my ($dbh, $sql, @bind_params) = @_;
  
  # Log the SQL with actual values instead of placeholders
#   my $sql_with_values = $sql;
#   for my $i (0 .. $#bind_params) {
#     #my $value = $bind_params[$i];
#     my $value = defined($bind_params[$i]) ? $bind_params[$i] : 'NULL';
#     # Escape any special characters like single quotes in values for logging
#     $value =~ s/'/''/g;  # Escape single quotes for SQL safety
#     $sql_with_values =~ s/\?/$value/;  # Replace placeholder with actual value
#   }
#   &LogOut(200, $sql_with_values, $SQLLog);
  # Always hide passwords, reset tokens and serials, whatever the log level.
  my $sql_log = $sql;
  if ($sql =~ /User_Password|User_Reset|User_Serial/i) {
    $sql_log .= ' [values not logged]';
  } else {
    # Fill the placeholders in one pass, so a ? inside a value is not mistaken for the next placeholder
    my @values = map { defined($_) ? "'" . $_ . "'" : 'NULL' } @bind_params;
    $sql_log =~ s/\?/@values ? shift(@values) : '?'/ge;
  }
  &LogOut(200, $sql_log, $SQLLog);

  my $sth = $dbh->prepare($sql);
  if (!$sth) {
      &LogOut(0, "Database: Failed to prepare statement: " . $dbh->errstr, $ErrorLog);
      return undef;
  }

  if ($sth->execute(@bind_params)) { 
      return $sth;
  } else {
      &LogOut(0, "Database: Failed to execute statement: " . $dbh->errstr, $ErrorLog);
      return undef;
  }
}

sub Mail_Send { # Sends mail to the listed user, with the associated values (to:, Subject, Message)
	my ($smtp, $MailTo, $MailFrom, $Subject, $Message) = @_;
  # Header values are one line each. No line breaks.
  foreach ($MailTo, $MailFrom, $Subject) { if (defined($_)) { s/[\r\n]+/ /g; } }
   # A line with only a dot ends the message early in SMTP
  if (defined($Message)) { $Message =~ s/^\./../mg; }
  unless ($MailTo) { &LogOut(100,"Mail_Send: No address for: $Subject", $ErrorLog); return; }
  
	&LogOut(10,qq|sending mail: $MailTo, $MailFrom, $Subject, $Message|, $LogFile);
	if ($mail_present) {
    unless ($smtp) { &LogOut(0,"Mail_Send: No SMTP connection. Not sent: $MailTo, $Subject", $ErrorLog); return; }
		$smtp->mail( "$MailFrom" ); 
  	$smtp->to( "$MailTo" ); 
  	#Prepare for sending data
		$smtp->data();
		# Set headers
		$smtp->datasend("To: $MailTo\n");
		$smtp->datasend("From: $MailFrom\n");
		$smtp->datasend("Subject: $Subject\n");
		$smtp->datasend("\n");
		#Send message
		$smtp->datasend("$Message\n");
		$smtp->datasend("Service process - Do not reply to this message.\n");
		$smtp->datasend("\n");
		# End message
		$smtp->dataend();  
	} else {
    &LogOut(0,"Mail not present: Would send mail: $MailTo, $MailFrom, $Subject, $Message", $ErrorLog);
  }
}

sub Mail_Open {
	if ($mail_present) {
		my $smtp = Net::SMTP->new($mail_server, Timeout => 60);
		if (!($smtp)) { 
			&LogOut(0, "Mail_Open: ERROR: Failed to Connect to SMTP for $mail_server", $ErrorLog); 
		} else {
			&LogOut(400, "Mail_Open: SMTP $mail_server open", $LogFile); 
		}
		return $smtp;
	}
}

sub Mail_Close  {
	($smtp) = @_;
	if ($mail_present && $smtp) {
		$smtp->quit;	
		&LogOut(400, "Mail_Close: Closing mail", $LogFile); 
	}
}

sub MailAttach { 
# Sends mail to the listed user, with the associated values (to:, Subject, Message)
	my ($MailTo, $MailFrom, $Subject, $Message, $GameFile, $PlayerID, $Turn) = @_;
  my $Path;
  unless ($mail_present) { &LogOut(0,"Mail not present: Would send attachment mail: $MailTo, $Subject", $ErrorLog); return; }
  foreach ($MailTo, $MailFrom, $Subject) { if (defined($_)) { s/[\r\n]+/ /g; } }
  
	&LogOut(300,"MailAttach: $MailTo, $MailFrom, $GameFile, $PlayerID, $Turn",$LogFile);
	use MIME::Lite;
	### Create the multipart container
	my $msg = MIME::Lite->new (
	  From => $MailFrom,
	  To => $MailTo,
	  Subject => $Subject,
	  Type =>'multipart/mixed'
	) or &LogOut(0,"MailAttach: Error creating multipart container: $!",$ErrorLog);
	
  $Message .= "Service process - Do not reply to this message. \n";
	### Add the text message part
	$msg->attach (
	  Type => 'TEXT',
	  Data => $Message
	) or &LogOut(0,"MailAttach: Error adding the text message part: $!",$ErrorLog);
		
	### Add the .m file
  $Path = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.m' . $PlayerID;
  unless (-f $Path) { &LogOut(0,"MailAttach: $Path is missing, not sending to $MailTo",$ErrorLog); return; }
	$msg->attach (
	   Type => 'binary',
	   Path => $Path,
	   Disposition => 'attachment'
	) or &LogOut(0,"MailAttach: Error adding $Path: $!",$ErrorLog);
  
  ### Add the merged team .m file, if there is one
  my $MergedPath = $Path . '.merged';
  if (-f $MergedPath) {
    $msg->attach (
      Type => 'binary',
      Path => $MergedPath,
      Disposition => 'attachment'
    ) or &LogOut(0,"MailAttach: Error adding $MergedPath: $!",$ErrorLog);
  }
	### Add the .xy file for the first turn
  if ($Turn eq '2400') { 
    $Path = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.xy';
    unless (-f $Path) { &LogOut(0,"MailAttach: $Path is missing, not sending to $MailTo",$ErrorLog); return; }
  	$msg->attach (
  	   Type => 'binary',
  	   Path => $Path,
  	   Disposition => 'attachment'
  	) or &LogOut(0,"MailAttach: Error adding $Path: $!",$ErrorLog);
	}
	### Send the Message
	MIME::Lite->send('smtp', $mail_server, Timeout=>60);
#	$msg->send;
  my $sent = eval { $msg->send; 1; };
	unless ($sent) { &LogOut(0,"MailAttach: Send failed for $MailTo: $@",$ErrorLog); return; }
	&LogOut(400,"MailAttach: Mail sent: $MailTo, $MailFrom, $GameFile, $PlayerID, $Turn",$LogFile); 
}

sub Email_List {  # Send email to a list of users
  # &Email_List(\@user_list, $Subject, $Message);
	my ($user_list, $Subject, $Message) = @_;
  my $user; 
  my $smtp = &Mail_Open;  
  for my $user (@$user_list) {
    &Mail_Send($smtp, $user, $mail_from, $Subject, $Message);
  }
  &Mail_Close($smtp);
}

sub Email_Turns { #email turns out to the appropriate players
	my ($GameFile, $GameVs, $Attach) = @_;
	&LogOut(400, "Email_Turns: GameFile: $GameFile, Attach: $Attach", $LogFile); 
  
	my %GameVals = %$GameVs;
  my $Subject;
	my $Message;
  my @CHK;
  my @CHK_Status;
  my @CHK_Name;
  my @CHK_Id;
  my %emailed_players;  # Track players already emailed

  #	while ( my ($key, $value) = each(%GameVals) ) { print "<P>$key => $value\n"; }
	# If you're emailing, only do so to people who have requested it
	# Otherwise mail the active people. 
  # This expects to get all the players. Filtering it by status is bad. 
  # Load email addresses for all players, and host if not in game  
	my ($User_Login, $Email, $PlayerID, $EmailTurn, $PlayerStatus, $Timezone) = &Load_EmailAddresses($GameFile);
  # Note starts at 1 except the host could be at 0 if not in game
	my @User_Login    = @$User_Login;
	my @Email         = @$Email; 
	my @PlayerID      = @$PlayerID;
	my @EmailTurn     = @$EmailTurn;
	my @PlayerStatus  = @$PlayerStatus;
	my @Timezone      = @$Timezone;
  my $user_count    = @User_Login;
	&LogOut(401, "Email_Turns: User Count $user_count for $GameFile", $LogFile); 

  # Use a hash to assign the player information accessible by the specific player ID. 
  my %Player;
  @Player{@$PlayerID}       = @$User_Login;
  my %PlayerEmail;
  @PlayerEmail{@$PlayerID}  = @$Email;
  my %PlayerSend;
  @PlayerSend{@$PlayerID}   = @$EmailTurn;
  my %PlayerStatus;
  @PlayerStatus{@$PlayerID} = @$PlayerStatus;
  my %Timezone;
  @Timezone{@$PlayerID}     = @$Timezone;
  while (my ($k, $v) = each %Player)       { &LogOut(400, "Email_Turns: Player Hash Entry: $k => $v", $LogFile); }
  while (my ($k, $v) = each %PlayerEmail)  { &LogOut(400, "Email_Turns: Email Hash Entry: $k => $v", $LogFile); }
  while (my ($k, $v) = each %PlayerStatus) { &LogOut(400, "Email_Turns: Status Hash Entry: $k => $v", $LogFile); }
  while (my ($k, $v) = each %Timezone)     { &LogOut(400, "Email_Turns: Timezone Hash Entry: $k => $v", $LogFile); }
  
  # With the Computer AI code, we need to run through the entries in the .chk file, not the number of players in the database
  # But with a game that hasn't started yet there's no CHK File.
  # Read the player information from the CHK File
  my $smtp = &Mail_Open;
  
  my $HST_FILE = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.hst';
  if (-e $HST_FILE) {  # Make sure there's a HST file at all
    &LogOut(400, "Email_Turns: Found Host File $HST_FILE", $LogFile); 
    @CHK = &Read_CHK($GameFile); # Get the current game values (incl info on deceased players)
   	my($Position) = '3';
    # To get the CHK entries to align with the player IDs
    push @CHK_Status, '';
    push @CHK_Name, '';
    push @CHK_Id, '';
   	while ($CHK[$Position]) {  # read in CHK File
   		my ($CHK_Status, $CHK_Name, $CHK_Id) = &Eval_CHKLine($CHK[$Position]);
      push @CHK_Status, $CHK_Status; # Note started at 0; 1 after the above push
      push @CHK_Name, $CHK_Name; # Note started at 0; 1 after the above push
      push @CHK_Id, $CHK_Id; # Note started at 0; 1 after the above push
      $Position++;  # Position ends +1 from all the entries
     } 
  } else { # If there's no HST file (not created game), email the players directly and return. 
    # Intentionally ignore EmailTurn and User_Status
    $Subject = "$mail_prefix " . $GameVals{'Subject'};
    $Message = $GameVals{'Message'}; 
    &LogOut(400, "Email_Turns: Email_List : S:$Subject, M:$Message", $LogFile); 
    push @Email, $PlayerEmail{0} if $PlayerEmail{0}; # Add the host email address
    # Deduplicate email addresses
    my %seen;
    my @unique = grep { !$seen{$_}++ } @Email;
    #&Email_List(\@unique, $Subject, $Message);
    foreach my $address (@unique) { &Mail_Send($smtp, $address, $mail_from, $Subject, $Message); }
    &Mail_Close($smtp);
    return;
  }
  
  # Use the CHK file for started games. 
  for my $i (0 .. $#CHK_Id) { # Loop through the list of all players in the game as indicated by CHK file, Computer AI or not, + potentially the host at position 0.
       		
    &LogOut(301, "Email_Turns: Loop $i : Player: $Player{$i}, Email: $PlayerEmail{$i}, PS: $PlayerStatus{$i}, TZ: $Timezone{$i}, CS: $CHK_Status[$i], CP: $CHK_Name[$i], CP: $CHK_Id[$i], for $GameFile", $LogFile); 

		# This subject line is here because it has the player information that isn't available until you get to here. 
		if ($GameVals{'Subject'}) { $Subject = "$mail_prefix " . $GameVals{'Subject'}; 
    } elsif ( $i == 0 ) { # If this is a host message
       #$Subject = qq|$mail_prefix New Turns for $GameFile - Year $GameVals{'HST_Turn'}|;
      $Subject = qq|$mail_prefix New Turns for $GameVals{'GameName'} ($GameFile) - Year $GameVals{'HST_Turn'}|;
 		} else { $Subject = qq|$mail_prefix New Turn for $GameVals{'GameName'} ($GameFile.m| . $i . qq|) - Year $GameVals{'HST_Turn'}|; }
		&LogOut(400, "Email_Turns: Subject: $Subject", $LogFile);
    
		$Message = $GameVals{'Message'} . "\n\n";
    # If there's a next turn scheduled, and the game isn't over
		if ($GameVals{'NextTurn'} > 0 && $GameVals{'GameStatus'} != 9 && $GameVals{'GameStatus'} != 4 && $GameVals{'GameType'} != 3 && $GameVals{'GameType'} != 4 ) {
      # Take into account player timezone
      my $dt = DateTime->from_epoch(
        epoch => $GameVals{'NextTurn'},
        time_zone => 'UTC'  # Assuming your stored time is in UTC
      );
      # Convert to the desired timezone
      #$dt->set_time_zone($Timezone{$i} || $timezone); # Default to config.pl timezone if otherwise undefined
      # Default to config.pl timezone if undefined or not a real time zone
      my $tz = $Timezone{$i} || $timezone;
      unless (DateTime::TimeZone->is_valid_name($tz)) { $tz = $timezone; }
      $dt->set_time_zone($tz);
			$Message .= "Next scheduled turn generation on or after " . $dt->strftime('%a %b %d %H:%M:%S %Y %Z');
			$Message .= ".\n\n";
		}
    #if (&checkbox($GameVals{'AsAvailable'}) == 1 ) { $Message .= "Turns will generate when all turns are in.\n\n"; }                  
    if (&checkbox($GameVals{'AsAvailable'}) == 1 && $GameVals{'GameStatus'} != 9 && $GameVals{'GameStatus'} != 4) { $Message .= "Turns will generate when all turns are in.\n\n"; }                                                                                                    

		#if ($GameVals{'ForceGen'} == 1  && $GameVals{'GameStatus'} != 4 ) { 
    if ($GameVals{'ForceGen'} == 1 && $GameVals{'GameStatus'} != 4 && $GameVals{'GameStatus'} != 9) {
			$Message .= qq|Automated generation will force $GameVals{'ForceGenTurns'} years at a time for the next $GameVals{'ForceGenTimes'} turns|;
			if ($GameVals{'HST_Turn'} eq '2400' || $GameVals{'HST_Turn'} eq '2401' ) { $Message .= ' not including years 2400 and 2401, which will generate only one year'; }
			$Message .= ".\n";
		}
		&LogOut(400, "Email_Turns: Message: $Message", $LogFile);

    if (exists $Player{$i} && $CHK_Status[$i] ne 'Deceased') { # Only send mail to DB / Human players that are not deceased.

      my $email = $PlayerEmail{$i};
      next unless $email;  # Skip if no email is present
      
      # Email logic
      &LogOut(400,"Email_Turns: Player: $Player{$i}, T: $PlayerEmail{$i}, $PlayerStatus{$i}, $Timezone{$i}, F: $mail_from, G: $GameVals{'GameFile'}, T: $GameVals{'HST_Turn'}, $Subject, $Message",$LogFile);
      if ($PlayerSend{$i} && $PlayerStatus{$i} != 3) { # Only send turn info to players with email enabled, who aren't banned
   		  if ( $i == 0 ) { # If this is email to the host
        	&LogOut(300,'Email_Turns: Emailing host',$LogFile);
   		   	&Mail_Send($smtp, $email, $mail_from, $Subject, $Message);
        } elsif ($Attach) {
             &LogOut(300, 'Email_Turns: Emailing player w attach', $LogFile);
             #my ($MailTo, $MailFrom, $Subject, $Message, $GameFile, $PlayerID, $Turn) = @_;
             &MailAttach($email, $mail_from, $Subject, $Message, $GameFile, $i, $GameVals{'HST_Turn'});
        } else {
          # If we're not including the attachment, there's no reason to tell a player more than once. 
          next if $emailed_players{$email}++;  # Skip if already emailed
          &LogOut(300, 'Email_Turns: Emailing player wo attach', $LogFile);
          &Mail_Send($smtp, $email, $mail_from, $Subject, $Message);
        }
      }
    }
 	}
  &Mail_Close($smtp);
}

sub Load_EmailAddresses {
  # Get the email addresses and add the host if they're not in the game. And Admin if admin did it. 
  # Host player ID will be 0.
	my ($GameFile) = @_;
	my (@User_Login, @Email, @PlayerID, @EmailTurn, @PlayerStatus, @Timezone);
  my %Host;
	&LogOut(300,"Load_EmailAddresses: Email game name: $GameFile",$LogFile);   
  my $sql = qq|SELECT Games.GameFile, GameUsers.User_Login, User.User_Email, GameUsers.PlayerID, User.EmailTurn, GameUsers.PlayerStatus, User.User_Timezone FROM User INNER JOIN (Games INNER JOIN GameUsers ON Games.GameFile = GameUsers.GameFile) ON User.User_Login = GameUsers.User_Login WHERE Games.GameFile = ? ORDER BY GameUsers.PlayerID;|;
	my $db = &DB_Open($dsn);
  # Get the player email addresses
	if (my $sth = &DB_Call($db,$sql,$GameFile)) {
		my $MailCounter = 0; # Game counter
    while (my $row = $sth->fetchrow_hashref()) {
      ($User_Login[$MailCounter], $Email[$MailCounter], $PlayerID[$MailCounter], $EmailTurn[$MailCounter], $PlayerStatus[$MailCounter], $Timezone[$MailCounter]) =  ($row->{'User_Login'}, $row->{'User_Email'}, $row->{'PlayerID'}, $row->{'EmailTurn'}, $row->{'PlayerStatus'}, $row->{'User_Timezone'});
			&LogOut(100,"      Load_EmailAddresses: $GameFile : User Name: $User_Login[$MailCounter] : PlayerID: $PlayerID[$MailCounter] : Email: $Email[$MailCounter], EmailTurn: $EmailTurn[$MailCounter], PlayerStatus: $PlayerStatus[$MailCounter], Timezone: $Timezone[$MailCounter]",$LogFile);
			$MailCounter++;
		}
    $sth->finish();
	}
  # Get the host's email address
  $sql = qq|SELECT Games.GameName, Games.HostName, User.User_Email, User.EmailTurn, User.User_Timezone FROM User INNER JOIN Games ON User.User_Login = Games.HostName WHERE Games.GameFile = ?;|;
#   if ( my $sth = &DB_Call($db,$sql, $GameFile)) { 
#     my $row = $sth->fetchrow_hashref(); %Host = %{$row}; 
#     $sth->finish();
#   }	
  if ( my $sth = &DB_Call($db,$sql, $GameFile)) { 
    if (my $row = $sth->fetchrow_hashref()) { %Host = %{$row}; }
    $sth->finish();
  }	
  # Only add the host if they're not in the game
  if (!grep { $_ eq $Host{'HostName'} } @User_Login) {
    push @User_Login, $Host{'HostName'};
    push @Email, $Host{'User_Email'};
    push @PlayerID, 0;  # The host doesn't have a player ID
    push @EmailTurn, $Host{'EmailTurn'}; # Use Host turn value to whether they get emailed
    push @PlayerStatus, 1; # Hosts are never banned, so Player Status is  effectively 1 
    push @Timezone, $Host{'User_Timezone'}; # 
  }
	&DB_Close($db);
	return \@User_Login, \@Email, \@PlayerID, \@EmailTurn,  \@PlayerStatus, \@Timezone;
}

sub GetTime {
	# Figure out all time values for this iteration. Global Values
	$CurrentEpoch = time();
	($Second, $Minute, $Hour, $DayofMonth, $WrongMonth, $WrongYear, $WeekDay, $DayofYear, $IsDST) = localtime($CurrentEpoch); 
	$Month = $WrongMonth + 1; 
	$Year = $WrongYear + 1900;
	$SecOfDay = ($Minute * 60) + ($Hour*60*60) + $Second;
	$CurrentDateSecs = $CurrentEpoch - $SecOfDay;
#	$Interval = 24 * 60 * 60;
	my $WeekofMonth = int(($DayofMonth - 1) / 7) + 1;
  
  return  ($Second, $Minute, $Hour, $DayofMonth, $Month, $Year, $WeekDay, $WeekofMonth, $DayofYear, $IsDST, $CurrentDateSecs);
}

# Returns CSecofDay along with everything else
sub CheckTime { #Determine information for a specified time in seconds of a day
	my($TimetoCheck) = @_;  # Pass in Epoch Time
	($CSecond, $CMinute, $CHour, $CDayofMonth, $CWrongMonth, $CWrongYear, $CWeekDay, $CDayofYear, $CIsDST) = localtime($TimetoCheck); 
	$CMonth = $CWrongMonth + 1; 
	$CYear = $CWrongYear + 1900;
	$CSecOfDay = ($CMinute * 60) + ($CHour*60*60) + $CSecond;
	return ($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST, $CSecOfDay);
}

sub GetTimeString {
	# Figure out all time values for this iteration and return formatted string
	my $CurrentEpoch = time();
	my ($Second, $Minute, $Hour, $DayofMonth, $WrongMonth, $WrongYear, $WeekDay, $DayofYear, $IsDST) = localtime($CurrentEpoch); 
	my $Month = $WrongMonth + 1; 
	my $Year = $WrongYear + 1900;
	my $SecOfDay = ($Minute * 60) + ($Hour*60*60) + $Second;
	$CurrentDateSecs = $CurrentEpoch - $SecOfDay;
#	$Interval = 24 * 60 * 60;
  my $WeekofMonth = int(($DayofMonth - 1) / 7) + 1;
	return sprintf "%2d/%02d/%04d %02d:%02d:%02d", $Month,$DayofMonth,$Year,$Hour,$Minute,$Second;
}

sub LogOut {
	my($Logging, $PrintString, $LogFile) = (@_);
  return if $Logging > $logging;   # Skip all work when this log level is disabled
  # Get Date information to set up logs to roll over weekly
  my $CurrentEpoch = time();
	my ($Second, $Minute, $Hour, $DayofMonth, $WrongMonth, $WrongYear, $WeekDay, $DayofYear, $IsDST) = localtime($CurrentEpoch); 
  my $CurrentLocaltime = scalar(localtime($CurrentEpoch));
	my $Month = $WrongMonth + 1; 
	my $Year = $WrongYear + 1900;
  my $WeekofMonth = int(($DayofMonth - 1) / 7) + 1;
  
  my $LogFileDate = $LogFile . '.' . $Year . '.' . $Month . '.' . $WeekofMonth; 
  # Keep each entry on one line, so text from a form cannot fake a second entry
  $PrintString =~ s/[\r\n]+/ | /g if defined($PrintString);
  if ($LogFile) {
    if (($Logging) <= 9) { $Logging = ' ' . $Logging; } # Fix for log file format
    if (($Logging) <= 99) { $Logging = ' ' . $Logging; } # Fix for log file format
		#$PrintString = localtime(time()) . ' : ' . $Logging . ' : ' . $PrintString;
		$PrintString = $CurrentLocaltime . ' : ' . $Logging . ' : ' . $PrintString;
    # Debug
#my $user = &get_user();
#$PrintString .= ": User: $user";
		#open (LOGFILE, ">>$LogFileDate");
		#print LOGFILE "$PrintString\n\n";
		#close LOGFILE;
   	if (open (LOGFILE, ">>$LogFileDate")) {
		  print LOGFILE "$PrintString\n\n";
		  close LOGFILE;
		} else { print STDERR "LogOut: cannot open $LogFileDate: $!: $PrintString\n"; }
    umask 0002; 
    chmod 0660, $LogFileDate; 
  } else { 
    #print "$PrintString\n"; 
    print STDERR "LogOut (no log file $LogFileDate): $PrintString\n"; 
  }
}

sub validate {
	my ($cgi, $session) = @_; # receive two args
	if ( $session->param("logged-in") ) {
    	return 1;  # if logged in, don't bother going further
	} else {
	print $cgi->header();

print <<eof;
<html>
<body>
<meta http-equiv="Refresh" content="900000;url=/">
You are not authorized to perform this function. 
</body></html>
eof
exit(0);
	}
}

sub show_html {
	# Take a HTML file and import it into the TH interface
	print '<td>';
	my ($File) = @_; 
  if (-f $File) { #Check to see if file is there.
    unless (open (IN_FILE, '<', $File)) {
      &LogOut(0,"show_html: cannot open $File!", $ErrorLog);
      print "</td>";
      return;
    }
    my(@File) = <IN_FILE>;
    close(IN_FILE);
		foreach my $key (@File) {
			if ($key =~ /\<html\>|\<HTML\>|\<body\>|\<BODY\>|\<title\>|\<TITLE\>|\<head\>|\<HEAD\>/) { next;}
			else { print "$key\n"; }
		}
	} else { print "<P>File $File not found.\n"; &LogOut(0, "show_html: File $File not found", $ErrorLog)}
	print '</td>';
}

sub show_notes {
  # Display a list of all the files in the /Notes folder and their text.
  use File::Find;
  my @htm_files;
  my $directory = $Dir_WWWRoot . '/Notes';
	# Display all the notes
	print '<td>';
  print "<h2>List of TH Tool Tips</h2>\n";  
  find(
      sub {
          if ( $_ =~ /\.htm$/i ) { # Check if the file ends with .htm
              push @htm_files, $File::Find::name;  # Add full path to the file
          }
      },
      $directory
  );

  # Print all .htm files
  foreach my $file (@htm_files) {
    my $filename = $file;
    $filename =~ s|.*/||;      # Remove the path
    $filename =~ s/\.[^.]+$//; # Remove the extension
    print "<P>$filename:\n";      
    open my $fh, '<', $file or &LogOut(0,"show_notes: cannot open $file!", $ErrorLog);
    while (my $line = <$fh>) {
      print $line;  # Print each line of the file
    }
    close $fh;
    print "\n";  # Add a newline after the file contents
  }
	print '</td>';
}


sub html_top {
	($cgi, $session) = @_;
	print "<html>\n";
	&html_head;
  print "<body>\n";
  # for black background                                                                                                                   
	#print "<body BACKGROUND=\"/images/bkgstar.gif\" BGCOLOR=\"#000000\" TEXT=\"#FFFFFF\" LINK=\"#FFFFFF\" ALINK=\"#FF0000\" VLINK=\"#FFFFFF\">\n";
	&html_banner($cgi, $session);
	&html_menu;
}

sub html_head {
	print "<head>\n";
	&html_title("TotalHost");
	&html_meta;
print <<eof;
<link rel="stylesheet" type="text/css" href="/chrometheme/chromestyle.css" />
<script type="text/javascript" src="/chromejs/chrome.js">
/***********************************************
* Chrome CSS Drop Down Menu- (c) Dynamic Drive DHTML code library (www.dynamicdr
ive.com)
* This notice MUST stay intact for legal use
* Visit Dynamic Drive at http://www.dynamicdrive.com/ for full source code
***********************************************/
</script>

<style>
.menulines{
border:1px solid white;
}
.menulines a{
text-decoration:none;
color:black;
}
</style>

<script language="JavaScript1.2">

/*
Highlight menu effect script: By Dynamicdrive.com
For full source, Terms of service, and 100s DTHML scripts
Visit http://www.dynamicdrive.com
*/

function borderize(what,color){
what.style.borderColor=color
}

function borderize_on(e){
if (document.all)
source3=event.srcElement
else if (document.getElementById)
source3=e.target
if (source3.className=="menulines"){
borderize(source3,"black")
}
else{
while(source3.tagName!="TABLE"){
source3=document.getElementById? source3.parentNode : source3.parentElement
if (source3.className=="menulines")
borderize(source3,"black")
}
}
}

function borderize_off(e){
if (document.all)
source4=event.srcElement
else if (document.getElementById)
source4=e.target
if (source4.className=="menulines")
borderize(source4,"white")
else{
while(source4.tagName!="TABLE"){
source4=document.getElementById? source4.parentNode : source4.parentElement
if (source4.className=="menulines")
borderize(source4,"white")
}
}
}
</script>

<script>
function Help( name ) {
  // if ( name.length > 8 ) name = name.substring( 0, 8 )
  name = "$WWW_Notes" + name + ".htm"
  var ifr = document.getElementById('ifr');
  ifr.setAttribute('src', name);
}
</script>
<script type="text/javascript" src="/sha1.js"></script>
<script type="text/javascript"> hash = hex_sha1("string"); </script>
<script>
const prefix = window.location.hostname.split('.')[0];
document.title = prefix.charAt(0).toUpperCase() + prefix.slice(1);</script>
</head>

eof
}

sub html_banner {
	($cgi, $session) = @_;
	#$hello = 'User: ' . $session->param("userlogin");
	$hello = 'User: ' . &html_escape($session->param("userlogin"));
	$cookie = $cgi->cookie('TotalHost');
	$id = $session->param("userid");
	$login = $session->param("userlogin");
	print qq|<table width=100%>\n|;
	print qq|<tr height=50>\n<td width=20% align=left><a href="/"><img src=$WWW_Image| . qq|$WWW_Banner alt="Total Host" border=0></a></td>\n|;
	print qq|<td name="notes"></td>|;

	if ( $cookie && $debug) { print qq|<td width=20%>Cookie: $cookie</td>\n|;}
 	if ( $session->param("logged-in") ) {
		print qq|<td width=10%>$hello</td>\n|;
 		print qq|<td align=right width=5%><a href=$WWW_Scripts/account.pl?action=logout>Log Out</a></td>\n|;
# 		print qq|<td align=right width=5%><a href=$WWW_Scripts/account.pl?action=logoutfull>Erase</a></td>\n|;
 	}
	print qq|</tr>\n</table>\n|;
}

sub html_left {
	my %menu_left = %{shift()};
# 	my(%menu_left) = %{$_[0]};   another way to do this
 	print qq|<table id="maintable" border="0" width="100%" cellspacing="10" cellpadding="0">\n|;
 	print qq|<tr id="left" valign="top">\n|;
 	print qq|<td width="$lp_width">\n|;
	print qq|<table border="0" width="$lp_width" cellspacing="0" cellpadding="0" onMouseover="borderize_on(event)" onMouseout="borderize_off(event)">\n|;
#	while( my ($menu, $url) = each %menu_left ) {
	foreach $menu (sort keys %menu_left) {
		$url = $menu_left{$menu};
		$menu =~ s/^[0-9]//;
		if ($menu =~ /_/) {
			$menu =~ s/_//;
			print qq|<tr><td width="100%" bgcolor="#E6E6E6"><font face="Arial" size="3"><b>$menu</b></font></td></tr>\n|;
		} else {
			print qq|<tr><td width="100%" class="menulines"><font face="Arial" size="2"><a href="$url">$menu</a></font></td></tr>\n|;
    	}
	}
	print qq|</table>\n|;

	print qq|<P><hr>\n|;
	print qq|<iframe id = "ifr" src="$WWW_Notes| . qq|blank.htm" name="your_name" marginwidth=0 marginheight=0 width="$lp_width" height="$height_help" frameborder="0" scrolling="auto"></iframe>\n|;
	print qq|<table border=0>\n|;
  # for black background
#  print qq|<table border="0" style="color: white; background: '/images/bkgstar.gif';">\n|; # Ensure the table is styled
	print qq|<tr>\n<td id="help" align=left>\n|;
# for black background
#  print qq|<tr>\n<td id="help" align="left" style="color: white; background-color: black;">\n|; # Set inline styles for black background and white text
	print qq|</td>\n</tr>\n|;
	print qq|</table>\n|;
}

sub html_right {
	my %menu_right = %{shift()};
	print qq|<td width="$rp_width">\n|;
	print qq|<table border="0" width="$rp_width" cellspacing="0" cellpadding="0">\n|;
 	print qq|<tr><td width="100%">TBD</td></tr>\n|;
	print qq|</table></td>\n|;
}

sub html_bottom {
	&html_footer;
	print "</body></html>";
}

sub html_meta {
	print qq|<meta name="description" content="Total Host">\n|;
	print qq|<meta name="keywords" content="Stars! games">\n|;
}

sub html_title {
	my ($title) = @_;
	print "<title>$title</title>";
}

sub html_menu {

print qq|<div class="chromestyle" id="chromemenu">|;
print qq|<ul>|;
print qq|<li><table width=200><tr width=200><td width=200></td></tr></table></li>|;
print qq|<li><a href="$WWW_Scripts/index.pl?lp=home">Home</a></li>|;
if ($session->param("userid")) { print qq|<li><a href="$WWW_Scripts/page.pl?lp=profile&cp=show_profile" rel="dropmenu3">Profile</a></li>|; }
if ($session->param("userid")) { print qq|<li><a href="$WWW_Scripts/page.pl?lp=game&cp=show_first_game&rp=games" rel="dropmenu4">Games</a></li>|; }
print qq|<li><a href="$WWW_Scripts/index.pl?lp=home" rel="dropmenu5">Quick Info</a></li>\n|;
print qq|</ul></div>|;

print qq|<!--3rd drop down menu -->\n|;
print qq|<div id="dropmenu3" class="dropmenudiv" style="width: 150px;">\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=profile&cp=show_profile&rp=my_games">My Profile</a>\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=profile_game&cp=show_first_game">My Games</a>\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=profile_race&cp=show_first_race&rp=my_races">My Races</a>\n|;
print qq|<a href="$WWW_Scripts/index.pl?lp=home&cp=started">Getting Started</a>\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=profile&cp=edit_password">Change Password</a>\n|;
print qq|</div>\n|;

print qq|<!--4th drop down menu -->\n|;
print qq|<div id="dropmenu4" class="dropmenudiv" style="width: 150px;">\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=game&cp=show_games&rp=games">Games</a>\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=profile_game&cp=show_first_game&rp=my_games">My Games</a>\n|;
print qq|<a href="$WWW_Scripts/page.pl?lp=game&cp=show_new&rp=my_games">New Games</a>\n|;
print qq|</div>\n|;

print qq|<!--5th drop down menu --> \n|;
print qq|<div id="dropmenu5" class="dropmenudiv" style="width: 150px;">\n|;
print qq|<a href="$WWW_Scripts/index.pl?lp=home&cp=features">Features</a>\n|;
print qq|<a href="$WWW_Scripts/index.pl?lp=home&cp=faq">FAQ</a>\n|;
print qq|<a href="$WWW_Scripts/index.pl?lp=home&cp=orderofevents">Order of Events</a>\n|;
print qq|<a href="$WWW_Scripts/index.pl?lp=home&cp=tips">Tips</a>\n|;
if ($session->param("userid")) { print qq|<a href="$WWW_Scripts/index.pl?lp=home&cp=downloads">Downloads</a>\n|; }
print qq|</div>\n|;

print <<eof;
<script type="text/javascript">
cssdropdown.startchrome("chromemenu")
</script>
eof
}

sub html_footer {
  #use Cwd;
  #print "Working Dir:" . getcwd() . " Path: $ENV{'PATH'} PERL5LIB: $ENV{'PERL5LIB'}, Display: $ENV{'DISPLAY'}";
	print qq|\n<hr>\n<font size="-1"><table width=100%><tr><td width=200></td><td><a href="$WWW_Scripts/index.pl?cp=privacypolicy">Privacy Policy</a></td><td><a href="$WWW_Scripts/index.pl?cp=termsofuse">Terms of Use</a></td><td><A href="mailto:TH\@corwyn.net">Contact Us</A></td></font>\n|;
}

sub clean_old_sessions {
  my $sessions;
  my @stat;
  my $days;
	# Clean the server
	if (int(rand(20)) == 1) { # Only run ~ 1 out of xtimes it's called
  		# expire old sessions
  		$sessions = $Dir_Sessions .'*';  # match all files in the sessions folder
  		while (my $file = glob($sessions)) {
    		@stat=stat $file;   # Age of file in seconds
    		$days = (time()-$stat[9]) / (60*60*24); # Age of file in days
    		if (-f $file) { unlink $file if ($days > 31); }
        #if (-f _) { unlink $file if ($days > 90); } in theory faster
  		}
	} 
}

sub get_cookie {
	my ($cgi) = @_; 
    $sessionid = $cgi->cookie('TotalHost') || undef;
	return ($sessionid);
}

sub print_cookie {
  # unused except for debug
  ($cgi) = @_;
  my $cookie = $cgi->cookie
    (-NAME	=>	'TotalHost', 
	 -VALUE	=>	"$sessionid", 
     -PATH => '/',
	 -EXPIRES=>	"+6M",
	 );
   print $cgi->header(-cookie=> [$cookie]);
#   my $cookie = $cgi->cookie('TotalHost'); 
#   # Check if the cookie exists
#   if (defined $cookie) {
#     # If the cookie is a single value (string)
#     print "Cookie value: $cookie\n";
#     
#     # If the cookie contains multiple key-value pairs
#     if (ref $cookie eq 'HASH') {
#     print "Cookie contains the following values:\n";
#       foreach my $key (keys %$cookie) {
#         print "$key => $cookie->{$key}\n";
#       }
#     }
#     } else {
#       print "No cookie named 'TotalHost' found.\n";
#     }
}

sub print_redirect {
	($cgi, $sessionid, $redirect) = @_;
     $cookie = $cgi->cookie
     (-NAME	=>	'TotalHost', 
 	 -VALUE	=>	"$sessionid", 
      -PATH => '/',
 	 -EXPIRES=>	"+6M",
 	 );
	print $cgi->redirect( -URL => $redirect, -cookie=> [$cookie]);
}

sub fixdate {
	my ($value) = @_;
	if ($value < 10) { $value = '0' . $value; }
	return $value;
}

sub SubmitTime{
	my ($daytime) = @_;
	my $answer = '';
 	if ($daytime < .0000579) { $answer = int($daytime*86400) . " seconds ago";} # Last 5 seconds
# 	elsif ($daytime < .04167) { $answer = int($daytime * 1440 ) . " minute(s) ago"; }
  elsif ($daytime < .04167) { $answer = "Recently";}
# 	elsif ($daytime < 1) { $answer = int($daytime * 24 ) . " hour(s) ago";}
# 	elsif ($daytime >= 1) { $answer = int($daytime) . " day(s) ago";}
# 	return $answer;
# }
  elsif ($daytime < 1) { $answer = int($daytime * 24 ) . " hour(s) ago";}
  elsif ($daytime < 31) { $answer = int($daytime) . " day(s) ago";}
  else {
    # Older than a month: years, months and days (average lengths, as only the age in days is known)
    my $d = $daytime;
    my $y = int($d / 365.25);  $d -= $y * 365.25;
    my $m = int($d / 30.4375); $d -= $m * 30.4375;   # 30.4375 = 365.25 / 12
    $d = int($d);
    $answer = join(', ', ($y ? "$y year(s)" : ()), ($m ? "$m month(s)" : ()), ($d ? "$d day(s)" : ())) . " ago";
  }
  return $answer;
}

#change nulls to "O"
sub checkboxnull {
  local($checkboxnull) = shift(@_);
	if (length($checkboxnull) == 0 ) { return(0); } 
	else {	return(1); }
}

sub checkbox {
	# fix checkbox results
	my ($fix) = @_;
	if ($fix) { $return = 1; } else { $return = 0; }
	return $return;
}

#change nulls to Yes or No
sub checkboxes {
	local($checkboxnull) = shift(@_);
	if (length($checkboxnull) == 0) { return('No'); }
	else { return('Yes'); }
}

sub checknull {  # Make something null return 0 else return the value
	my ($value) = @_;
	if ($value eq '') { return 0;}
	else { return $value;}
}

sub list_games {
	my ($sql, $type, @bind_params) = @_; #my ($sql, $type) = @_;
	my $db = &DB_Open($dsn);
	my $countgames=0;
  my $rp;
	print qq|<h2>$type</h2>\n|;
	print "<table border = 1>\n";
  print "<tr><th></th><th>Name</th><th>Status</th><th>Host</th><th>Schedule</th><th>Description</th></tr>\n";
	if (my $sth = &DB_Call($db,$sql,@bind_params)) { #if (my $sth = &DB_Call($db,$sql)) {
    while (my $row = $sth->fetchrow_hashref()) {
      $countgames++;
    	#($GameName, $GameFile, $GameStatus, $GameDescrip, $HostName, $NewsPaper) = ($row->{'GameName'}, $row->{'GameFile'}, $row->{'GameStatus'}, $row->{'GameDescrip'}, $row->{'HostName'}, $row->{'NewsPaper'});
    	($GameName, $GameFile, $GameStatus, $GameDescrip, $HostName, $NewsPaper, $GameType, $HourlyTime, $AsAvailable, $DayFreq, $HourFreq, $DailyTime, $Teams) = ($row->{'GameName'}, $row->{'GameFile'}, $row->{'GameStatus'}, $row->{'GameDescrip'}, $row->{'HostName'}, $row->{'NewsPaper'}, $row->{'GameType'}, $row->{'HourlyTime'}, $row->{'AsAvailable'}, $row->{'DayFreq'}, $row->{'HourFreq'}, $row->{'DailyTime'}, $row->{'Teams'});
      # These three are only printed below, so make them safe to print
      $GameName = &html_escape($GameName); $GameDescrip = &html_escape($GameDescrip); $HostName = &html_escape($HostName);
      #if ($GameStatus == 6) { next; }  # Don't need to display games being created.
       
      if ($NewsPaper) { $rp = 'show_news'; } else { $rp = 'my_games'; } # The URL should only include news if there's news.
 			print qq|<tr>|;
			# Display Game Status
			print qq|<td><img src="$StatusBall{$GameStatus[$GameStatus]}" alt='$GameStatus[$GameStatus]' border="0"></a></td>\n|;
			# change the links for new games and running games, since their results should be different
			if ($GameStatus == 6 || $GameStatus == 7) {
				#Display Game Name
				print qq|<td>&nbsp&nbsp<a href=$WWW_Scripts/page.pl?lp=game&cp=show_game&rp=$rp&GameFile=$GameFile>$GameName</a></td>|;
			} else {
				#Display Game Name
				print qq|<td>&nbsp&nbsp<a href=$WWW_Scripts/page.pl?lp=game&cp=show_game&rp=$rp&GameFile=$GameFile>$GameName</a></td>|;
			}
			# Display Game Status
			print qq|<td>$GameStatus[$GameStatus]</td>\n|;
			# Display Game Host
			print qq|<td>$HostName</td>\n|;
      # Print turn generation schedule
      print '<td>';
      print &show_schedule( $GameType, $HourlyTime, $AsAvailable, $DayFreq, $HourFreq, $DailyTime, 1); 
      print '</td>';
			# Display Game Description
			print qq|<td>$GameDescrip</td>\n|;
			print qq|</tr>\n|;
  	}
		if (!($countgames)) { print "<tr><td>&nbsp&nbsp No Games Found</td></tr>"; }
    $sth->finish();
	} else { &LogOut(10,"list_games: ERROR Finding list_games",$ErrorLog); }
	print "</table>\n";
	&DB_Close($db);
}

sub rp_list_games {
	my ($sql, $type, $rp_default, @bind_params) = @_; #my ($sql, $type, $rp_default) = @_;
	my $db = &DB_Open($dsn);
	my $countgames=0;
	print qq|<u>$type</u>\n|;
	print "<table>\n";
	if (my $sth = &DB_Call($db,$sql,@bind_params)) { #if (my $sth = &DB_Call($db,$sql)) {
    while (my $row = $sth->fetchrow_hashref()) {
 			$countgames++;
 	    ($GameName, $GameFile, $GameStatus) = ($row->{'GameName'}, $row->{'GameFile'}, $row->{'GameStatus'});
      $GameName = &html_escape($GameName); # only printed below
 			print qq|<tr><td>|;
 			print  qq|<img src="$StatusBall{$GameStatus[$GameStatus]}" alt='$GameStatus[$GameStatus]' border="0"></a>|; 
#       if ($GameStatus == 7) { print qq|&nbsp&nbsp<a href=$WWW_Scripts/page.pl?lp=game&cp=show_game&rp=show_news&GameFile=$GameFile>$GameName</a>|;
#       } else { print qq|&nbsp&nbsp<a href=$WWW_Scripts/page.pl?lp=game&cp=show_game&rp=show_news&GameFile=$GameFile>$GameName</a>|; }
      my $rp = $row->{'NewsPaper'} ? 'show_news' : $rp_default;
      print qq|&nbsp&nbsp<a href=$WWW_Scripts/page.pl?lp=game&cp=show_game&rp=$rp&GameFile=$GameFile>$GameName</a>|;           
 			print qq|</td></tr>\n|;
		}
		if (!($countgames)) { print "<tr><td>&nbsp&nbsp No Games Found</td></tr>"; }
    $sth->finish();
	} else { &LogOut(10,"ERROR: Finding list_games",$ErrorLog); }
	print "</table>\n";
	&DB_Close($db);
}

sub LoadGamesInProgress {
	#my ($db,$sql) = @_;
  my ($db,$sql,@bind_params) = @_;
	my $GameCounter = 0;  # Game counter
  my @GameData;         # Was a global, so a second call kept the first call's games
	#if (my $sth = &DB_Call($db,$sql)) {
  if (my $sth = &DB_Call($db,$sql,@bind_params)) {
    while (my $row = $sth->fetchrow_hashref()) {  # Load all game values into the array
      my %GameValues = %{$row};
#			while ( my ($key, $value) = each(%GameValues) ) { print "$key => $value\n"; }
			$GameData[$GameCounter] = { %GameValues };
			$GameCounter++;
		}
    $sth->finish();
	}
#   	for $href ( @GameData ) { print "{ "; for $role ( keys %$href ) { print "$role=$href->{$role} "; } print "}\n"; }
	return \@GameData;
} 

sub Game_Version { # Returns the Stars! version a game was created with
  my ($GameFile) = @_;
  my $GameVersion = '2.6jrc4'; # Games created before versions were tracked
  my $db = &DB_Open($dsn);
  if (my $sth = &DB_Call($db, qq|SELECT GameVersion FROM Games WHERE GameFile = ?;|, $GameFile)) {
    if (my $row = $sth->fetchrow_hashref()) { $GameVersion = $row->{'GameVersion'} if $row->{'GameVersion'}; }
    $sth->finish();
  }
  &DB_Close($db);
  return $GameVersion;
} 

sub Make_CHK { # Updates the .chk file for a game
	my($GameFile) = @_;
  unless (&valid_gamefile($GameFile)) { &LogOut(0,"Make_CHK: Invalid GameFile $GameFile",$ErrorLog); return; }
	my $HST_FILE = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.hst';
  # Don't run if there's no HST file
  if (-e $HST_FILE) {
    #my($CheckGame) = $WINE_executable . ' -v ' . "$Dir_WINE\\$WINE_Games\\\\$GameFile\\\\$GameFile\.hst";
    #my($CheckGame) = $WINE_executable . ' -v ' . "$Dir_WINE$WINE_Games\\$GameFile\\$GameFile.hst";
    my $CheckGame;
    if (&Game_Version($GameFile) eq '2.6k') {
      $CheckGame = "$Stars26k_executable -v $HST_FILE";
    } else {
      # Stars! does not like forward slashes as command-line parameters
      $CheckGame = $WINE_executable . ' -v ' . "$Dir_WINE\\$WINE_Games\\\\$GameFile\\\\$GameFile\.hst";
    }

    my $chkfile = "$Dir_Games/$GameFile/$GameFile" . '.chk';
    #sleep 2;
    &LogOut(200, "Make_CHK: Running for $GameFile, $CheckGame, $chkfile", $LogFile);  
    my $before = time(); #Get the current time before creating the .chk file
    my $exit_status = &call_system($CheckGame,0); # Make_CHK
    # wait for the chk file to change.
    my $timeout = 4;
    my $waited = 0;
    while ($waited < $timeout) {
      last if (-f $chkfile && (stat($chkfile))[9] >= $before);
      sleep 1;
      $waited++;
    }
    if ($waited >= $timeout) { &LogOut(0, "Make_CHK: Timed out waiting for $chkfile", $ErrorLog); }

     # Wait if the .chk file is in use
    # BUG: AI Suggested replacement code
#     my $lockfile = "$Dir_Games/$GameFile/$GameFile.chk.lock";
#     open(my $lock_fh, '>', $lockfile) or &LogOut(400, "Make_CHK: Failed to open lockfile: $!", $LogFile);
#     flock($lock_fh, LOCK_EX) or &LogOut(400, "Make_CHK: Failed to lock lockfile: $!", $LogFile);
#     &LogOut(200, "Make_CHK: Running for $GameFile, $CheckGame, $chkfile", $LogFile);  
#     my $exit_status = &call_system($CheckGame,0); # Make_CHK
#     flock($lock_fh, LOCK_UN);
#     close $lock_fh;
#     unlink $lockfile;

    if (-f $chkfile) {
      umask 0002; 
      chmod 0660, $chkfile; 
    }
    &LogOut(200, "Make_CHK: done for $GameFile, $CheckGame, $chkfile", $LogFile);  
  } else { &LogOut(400, "Make_CHK: no HST file $HST_FILE", $LogFile); }
  # print "Command failed with exit status: $exit_status\n";
}

sub Read_CHK { 
# Returns the values from an existing .chk file for a game
	my($GameFile) = @_;
	my @CHK;
	my $CHK_FILE = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.chk';
	my $HST_FILE = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.hst';
  &LogOut(400, "Read_CHK: Running for $CHK_FILE", $LogFile);
  if (-e $HST_FILE) {  # Make sure there's a HST file at all
    # If for some reason there's no .chk file, make one. 
    unless (-e $CHK_FILE ) { # Only execute if CHK_FILE does not exist
      &Make_CHK($GameFile); 
      &LogOut(100,"Read_CHK: Read_CHK running Make_CHK for $GameFile",$LogFile); # Read_CHK 
    } 
#     my $chk_open = open (IN_CHK,$CHK_FILE) || &LogOut(0,"Read_CHK: Cannot open stupid .chk file $CHK_FILE for $GameFile",$ErrorLog);
#     chomp (@CHK = <IN_CHK>);
#    	close(IN_CHK);

    if (open (my $in_chk, '<', $CHK_FILE)) {
      chomp (@CHK = <$in_chk>);
   	  close($in_chk);
      # Stars! under Wine writes Windows line endings
      foreach my $line (@CHK) { $line =~ s/\r$//; }
    } else { &LogOut(0,"Read_CHK: Cannot open .chk file $CHK_FILE for $GameFile: $!",$ErrorLog); }

    # Remove all occurrences of carriage return (^M)
    #foreach my $line (@CHK) {     $line =~ s/\r//g;  }
  } else { &LogOut(400, "Read_CHK: no HST file $HST_FILE", $LogFile); }
 	return @CHK;
}

sub Valid_CHK {
# A simple test to see if the CHK file is ok
	my($GameFile) = @_;
	my @CHK;
	my $CHK_FILE = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.chk';
	my $HST_FILE = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.hst';
  my $error;
  &LogOut(400,"valid_CHK: CHK_FILE: $CHK_FILE,  HST_FILE: $HST_FILE for  $GameFile",$LogFile);
  unless (-e $CHK_FILE ) { # Only execute if CHK_FILE does not exist
   &LogOut(0,"valid_CHK: .chk file $CHK_FILE for $GameFile does not exist.",$ErrorLog);
   return 0;
  } 
  unless (open (IN_CHK, '<', $CHK_FILE)) {
    &LogOut(0,"Valid_CHK: Cannot open .chk file $CHK_FILE for $GameFile",$ErrorLog);
    $error .=  "Cannot open .chk file for $GameFile\n";
    return 0;
  }
  
  chomp (@CHK = <IN_CHK>);
  #foreach my $line (@CHK) { $line =~ s/\r//g; }
 	close(IN_CHK);
  # Does the 3rd line include "Year:"
  unless ($CHK[2] =~ /^\d{2}\/\d{2}\/\d{2} \d{2}:\d{2}:\d{2} - ".*?" Year:/) { $error .= "Missing Year: from CHK file\n"; }
  # Do any lines include "ERROR"
  foreach my $line (@CHK) { if ($line =~ /\bERROR\b/) {  $error .= "ERROR in .chk file\n"; } }
  if ($error) {
    &LogOut(0,"valid_CHK: $error in .chk file $CHK_FILE for $GameFile",$ErrorLog);
    return 0;
  } else { return 1; }
}

# sub Eval_CHK { 
# # Evaluate the existing .CHK file for a game and determine if all turns are in.
# 	my($GameFile) = @_;
# 	my($File) = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.chk'; 
# 	my($ToGenerate) = 'True';	
#   
# # 	if (-f $CHKFile) { #Check to see if .CHK file is there.
# # 		# Read in appropriate .CHK file
# # 		open (IN_CHK,$CHKFile) || &LogOut(0,"Eval_CHK: Cannot open .chk file $CHKFile",$ErrorLog);
# # 		my(@CHK) = <IN_CHK>;
# #     #foreach my $line (@CHK) { $line =~ s/\r//g; }
# # 	 	close(IN_CHK);
# #     
#   if (-f $File) { #Check to see if .CHK file is there.
#     # Read in appropriate .CHK file
#     unless (open (IN_FILE, '<', $File)) {
#       &LogOut(0,"Eval_CHK: Cannot open .chk file $File",$ErrorLog);
#       return;
#     }
#     my(@CHK) = <IN_FILE>;
#     close(IN_FILE);
#     my($Position) = '3';
#     while (@CHK[$Position]) { # For each line, check to see if turn is not in
#       if (index(@CHK[$Position], 'turned in') == -1) { $ToGenerate = 'False'; }
#       $Position++;  	
#     }
#   }
# 	# If there is no .chk file, don't auto generate just to be safe	
#   # And try to create one for the next loop.
# 	else { $ToGenerate = 'False'; &Make_CHK($GameFile);  &LogOut(100,"Read_CHK: Make_CHK but do not generate for $GameFile",$ErrorLog); }
# 	return($ToGenerate);
# }

sub Eval_CHKLine { 
# Evaluate one of the lines from a .chk file
	my ($ChkResult) = @_;
	my ($ChkStatus, $ChkName, $ChkId) = ('', '', '');
	# Possible results: turned in, still out, not in the right game, dead, not on the right year, error, hack (hacked race)
	foreach my $key (keys(%TurnResult)) {  # This should be declared locally
		if (index($ChkResult, $key) >= 0 ) { $ChkStatus = $TurnResult{$key}; } # If the string includes the index value from %TurnResult
	}
	$ChkName = $ChkResult;
	$ChkName =~ s/(.*: )(\")(.*)(\")(.*)/$3/;
  $ChkId = $ChkResult;
  $ChkId =~ s/^(.*\s-\s)(\d+):.*/$2/; 
  &LogOut(500,"Eval_CHKLine: $ChkStatus, $ChkName, $ChkId, $ChkResult",$LogFile);
	if ($ChkStatus) { return $ChkStatus, $ChkName, $ChkId; }
	else { 
    &LogOut(500,"Eval_CHKLine: Fail for no \$ChkResult in TurnResult array, $ChkResult",$ErrorLog);
    return "Error: $ChkResult", '', ''; 
  }
}

# Check to see if all the turns have arrived taking everything into account
# Stars reported status, host-defined player status
sub Turns_Missing {
	my ($GameFile) = @_;
	my $TurnsMissing = 0;
	my @Status;
  my @CHK;
	my %Values;
 	my $CHKFile = $Dir_Games . '/' . $GameFile . '/' . $GameFile . '.chk';
  &Make_CHK($GameFile);
  
	# Determine the number of players in the .chk File
	if (-f $CHKFile) { #Check to see if .chk file is there.
		&LogOut(200,"Turns_Missing: Reading .chk File $CHKFile",$LogFile);
    @CHK = &Read_CHK($GameFile);
    
		for (my $i=3; $i <= @CHK - 1; $i++) { # Skip over starting lines
			my $id = $i - 2;
			$Status[$id] = $CHK[$i];
		}
	} else {
    # No .chk file. Treat this game as not ready, and let the other games carry on. 
    &LogOut(0,"Turns_Missing: Cannot find .chk file $CHKFile for $GameFile",$ErrorLog); 
    return 1;
   } 
 
	# Run through all the players in the database and check status	
	$sql = qq|SELECT GameUsers.PlayerID, GameUsers.PlayerStatus FROM Games INNER JOIN GameUsers ON Games.GameFile = GameUsers.GameFile WHERE GameUsers.GameFile = ? AND GameUsers.PlayerStatus=1;|;
  my $db = &DB_Open($dsn);
	if (my $sth = &DB_Call($db,$sql,$GameFile)) { 
    while (my $row = $sth->fetchrow_hashref()) { 
      %Values = %{$row};  
			#if ((index($Status[$Values{'PlayerID'}], 'turned in') == -1) && (index($Status[$Values{'PlayerID'}], 'dead') == -1)) {
      if ((index($Status[$Values{'PlayerID'}], 'turned in') == -1) && (index($Status[$Values{'PlayerID'}], 'partially done') == -1) && (index($Status[$Values{'PlayerID'}], 'dead') == -1)) { 
        &LogOut(300,"Turns_Missing: OUT $Values{'PlayerID'}: $Status[$Values{'PlayerID'}]",$LogFile); 
        $TurnsMissing = 1;
        last;  # Exit the while loop if TurnsMissing is true  
      }
			else { &LogOut(300,"Turns_Missing: IN $Values{'PlayerID'}: $Status[$Values{'PlayerID'}]",$LogFile);  }
		} 
    $sth->finish(); 
	}
  &DB_Close($db);
	if ($TurnsMissing) { &LogOut(200,"Turns_Missing: $TurnsMissing : .x files are missing for $GameFile",$LogFile) } else { &LogOut(200,"All .x files are in for $GameFile",$LogFile); }
	return $TurnsMissing;
}

sub UpdateNextTurn { #Update the database for the time that the next turn should generate.
	my($db,$NextTurn, $GameFile, $LastTurn) = @_;
	my $upd = "UpdateNextTurn for $GameFile updated to $NextTurn: " . localtime($NextTurn);
	&LogOut(50,$upd,$LogFile);
	$sql = qq|UPDATE Games SET NextTurn = ? WHERE GameFile = ?;|;
	if (my $sth = &DB_Call($db,$sql,$NextTurn, $GameFile)) { 
    $sth->finish();
    return 1;	
  } 
	else { return 0; }
}

sub UpdateLastTurn { 
#Update the database for the time that the next turn should generate.
	my($db, $LastTurn, $GameFile) = @_;
	my $upd = "UpdateLastTurn: Last turn for $GameFile updated to $LastTurn: " . localtime($LastTurn);
	&LogOut(50,$upd,$LogFile);
	$sql = qq|UPDATE Games SET LastTurn = ? WHERE GameFile = ?;|;
	if (my $sth = &DB_Call($db,$sql,$LastTurn, $GameFile)) {
    $sth->finish(); 
    return 1;	
  } 
	else { return 0; }
}

sub FixNextTurnDST {
    # Adjusts the next turn time if DST changes between turns
    # Arguments:
    #   $NextTurn - the timestamp of the next turn
    #   $LastTurn - the timestamp of the last turn
    #   $Display  - a flag to determine if this is for display purposes
	  # Display determines whether you're trying to display information that's already been 
	  # changed so it needs to be adjusted in the other direction.

    my ($NextTurn, $LastTurn, $Display) = @_;

    # Create DateTime objects for LastTurn and NextTurn
    my $dt_last = DateTime->from_epoch(epoch => $LastTurn, time_zone => $timezone);
    my $dt_next = DateTime->from_epoch(epoch => $NextTurn, time_zone => $timezone);
    
    # Determine DST status for LastTurn and NextTurn
    my $last_is_dst = $dt_last->is_dst;
    my $next_is_dst = $dt_next->is_dst;

    # Check and adjust based on DST difference
    if ($Display) {
        # If displaying the next turn time
        if ($last_is_dst == $next_is_dst) {
            return $NextTurn;  # No adjustment needed
        } elsif ($last_is_dst && !$next_is_dst) {
            return $NextTurn + 3600;  # DST -> standard time (add an hour)
        } elsif (!$last_is_dst && $next_is_dst) {
            return $NextTurn - 3600;  # standard time -> DST (subtract an hour)
        }
    } else {
        # If actually adjusting the next turn time
        if ($last_is_dst == $next_is_dst) {
            return $NextTurn;  # No adjustment needed
        } elsif (!$last_is_dst && $next_is_dst) {
            return $NextTurn + 3600;  # standard time -> DST (add an hour)
        } elsif ($last_is_dst && !$next_is_dst) {
            return $NextTurn - 3600;  # DST -> standard time (subtract an hour)
        }
    }
    
    # Log error if something unexpected happens
    &LogOut(0, "FixNextTurnDST: Unexpected DST status NextTurn: $NextTurn, LastTurn: $LastTurn", $ErrorLog);
    return $NextTurn;
}

sub DailyTurnTime {
  # $DailyTime o'clock, $DaysToAdd calendar days after the day containing $FromEpoch, in server time.
  # Unlike adding 86400 seconds per day, this stays at the same clock time when the clocks change.
  my ($FromEpoch, $DaysToAdd, $DailyTime) = @_;
  require POSIX;
  my @t = localtime($FromEpoch);
  return POSIX::mktime(0, 0, $DailyTime, $t[3] + $DaysToAdd, $t[4], $t[5], 0, 0, -1);
}

sub GenerateTurn { # Generate a turn and refresh files
	use File::Copy;
	my($NumberofTurns, $GameFile) = @_;
   # Both of these go on a command line
  unless (&valid_gamefile($GameFile)) { &LogOut(0,"GenerateTurn: Invalid GameFile $GameFile",$ErrorLog); return 0; }
  unless (defined($NumberofTurns) && $NumberofTurns =~ /^\d+$/ && $NumberofTurns >= 1) { $NumberofTurns = 1; }
  if ($NumberofTurns > $max_forcegen) { $NumberofTurns = $max_forcegen; }

	# Backup the existing Turn
	#if ($turn = &Game_Backup($GameFile)) { &LogOut(200,"GenerateTurn: Gamefile $GameFile Backed up for Turn: $turn",$LogFile); }
  my $turn_before = &Game_Backup($GameFile);
	if ($turn_before) { &LogOut(200,"GenerateTurn: Gamefile $GameFile Backed up for Turn: $turn_before",$LogFile); }

  # Delete any .merged files before generating new turn (but after they're backed up)
  my $game_dir = $Dir_Games . '/' . $GameFile;
  my $dh;
  #opendir($dh, $game_dir) or &LogOut(0, "GenerateTurn: Can't opendir $game_dir: $!", $ErrorLog);
  unless (opendir($dh, $game_dir)) {
    &LogOut(0, "GenerateTurn: Can't opendir $game_dir: $!", $ErrorLog);
    return 0;
  }
  while (my $file = readdir($dh)) {
    if ($file =~ /\.merged$/ && -f "$game_dir/$file") {
      unlink("$game_dir/$file") or &LogOut(0, "GenerateTurn: Failed to delete $game_dir/$file: $!", $ErrorLog);
      &LogOut(100, "GenerateTurn: Deleted $game_dir/$file", $LogFile);
    }
  }
  closedir($dh);
  
	# Generate the actual Stars! turns
	# There is a Stars! bug when you generate this way from the command line with / the .x[n] file isn't deleted.
	# So you have to use \ (eg d:\th\games instead of d:/th/games)
  # Because Stars! does the forcegen, there are no backups of the interim turns
  
	#my($GenTurn) = $WINE_executable . ' -g' . $NumberofTurns . ' ' . "$Dir_WINE\\$WINE_Games\\\\$GameFile\\\\$GameFile\.hst";
  #my($GenTurn) = $WINE_executable . ' -g' . $NumberofTurns . ' ' . "$Dir_WINE$WINE_Games\\$GameFile\\$GameFile.hst";
  my $GenTurn;
  if (&Game_Version($GameFile) eq '2.6k') {
    $GenTurn = "$Stars26k_executable -g$NumberofTurns $Dir_Games/$GameFile/$GameFile.hst";
  } else {
    $GenTurn = $WINE_executable . ' -g' . $NumberofTurns . ' ' . "$Dir_WINE\\$WINE_Games\\\\$GameFile\\\\$GameFile\.hst";
  }

  #print "\tGenerating a turn for $GameFile\n";
  &LogOut(200, "GenerateTurn: Generating a turn for $GameFile for $GenTurn", $LogFile);    
	#my $exit_status = &call_system($GenTurn,2); # GenerateTurn
  my $exit_status = &call_system($GenTurn,2,1); # GenerateTurn; stars-host returns 1 even on success, the year check below decides
  &LogOut(200, "GenerateTurn: Done Generating a turn for $GameFile with $GenTurn", $LogFile);
  # Did the year in the host file actually move?
  my ($Magic, $lidGame, $ver, $turn_after) = &starstat($Dir_Games . '/' . $GameFile . '/' . $GameFile . '.hst');
  unless ($turn_after && $turn_before && $turn_after > $turn_before) {
    &LogOut(0, "GenerateTurn: Turn did NOT generate for $GameFile (before: $turn_before, after: $turn_after, exit: $exit_status)", $ErrorLog);
    return 0;
  }
  return 1;
	#sleep 4;
}	

sub Game_Backup {  # Backup the current game folder
	my ($file_name) = @_;
	use File::Copy;
	# Copy the file to a backup location
 	my($Game_Source)= $Dir_Games . '/' . $file_name ;  #
	my ($HST_File) = $Game_Source . '/' . $file_name . '.hst';
	my($Magic, $lidGame, $ver, $turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($HST_File);
	my $Game_Backup = $Game_Source . '/' . $turn; 
	#opendir(DIR, $Game_Source) or &LogOut(0,"<P>Game_Backup: Can\'t opendir $Game_Source for Backup",$ErrorLog); 
  unless (opendir(DIR, $Game_Source)) {
    &LogOut(0,"Game_Backup: Can't opendir $Game_Source for Backup", $ErrorLog);
    return;
  }
#   my $call = "mkdir $Game_Backup";
#   my $exit_code = &call_system($call);  # Where 0 is success
  unless (-d $Game_Backup) {
    umask 0002;
    unless (mkdir $Game_Backup) { &LogOut(0,"Game_Backup: Cannot create $Game_Backup: $!", $ErrorLog); }
  }

	#mkdir $Game_Backup;
  &LogOut(100,"Backup: $Game_Backup", $LogFile);
	while (defined($file = readdir(DIR))) {
		# Skip forward unless it's actually a file
 		next unless (-f "$Game_Source/$file");
	 	my($Game_Source)= $Game_Source . '/' . $file;  #
	 	my($Game_Destination)= $Game_Backup . '/' . $file;  #w
		&LogOut(400,"Game_Backup: $Game_Source > $Game_Destination", $LogFile);
	 	copy($Game_Source, $Game_Destination);
	}
	closedir(DIR);
	return $turn;
}

sub MergeFiles { # Merge team files
  my ($GameFile) = @_;
  use File::Copy;
  my $game_dir = $Dir_Games . '/' . $GameFile;
  my $db = &DB_Open($dsn);

  # Get all players with a team assignment
  my $sql = qq|SELECT PlayerID, Team FROM GameUsers WHERE GameFile = ? AND Team > 0 ORDER BY Team, PlayerID;|;
  my %teams;
  if (my $sth = &DB_Call($db, $sql, $GameFile)) {
    while (my $row = $sth->fetchrow_hashref()) {
      push @{$teams{$row->{'Team'}}}, $row->{'PlayerID'};
    }
    $sth->finish();
  } else {
    &LogOut(0, "MergeFiles: Failed to query GameUsers for $GameFile", $ErrorLog);
    &DB_Close($db);
    return;
  }
  &DB_Close($db);

  foreach my $team (keys %teams) {
    my @players = @{$teams{$team}};
    next unless scalar(@players) > 1;  # Nothing to merge for a solo team

    foreach my $target (@players) {
      my $target_m   = $game_dir . '/' . $GameFile . '.m' . $target;
      my $merged_file = $target_m . '.merged';
      my @others = grep { $_ != $target } @players;

      # First merge: target.m + first_other.m -> merged_file
      my $other_m  = $game_dir . '/' . $GameFile . '.m' . $others[0];
      #my $cmd = "perl $Dir_Scripts/StarsMerge.pl $target_m $other_m $merged_file";
      #my $exit_code = &call_system($cmd, 2);
      # To make this run correctly in the context of TurnMake.sh
#       my $cmd = "/usr/bin/env $PERL5LIB perl $Dir_Scripts/StarsMerge.pl $target_m $other_m $merged_file";
#       my $exit_code = system($cmd);
      my @cmd = ('/usr/bin/env', $PERL5LIB, 'perl', "$Dir_Scripts/StarsMerge.pl", $target_m, $other_m, $merged_file);
      my $exit_code = system(@cmd);
      my $cmd = join(' ', @cmd);   # for the log line below
            
      &LogOut(100, "MergeFiles: $cmd (exit: $exit_code)", $LogFile);
      if (defined $ENV{'GATEWAY_INTERFACE'}) { 
        print "<br>" . (split(/\//, $target_m))[-1] . " &lt; " . (split(/\//, $other_m))[-1] . " =&gt; " . (split(/\//, $merged_file))[-1] . "\n";
      }

      # Subsequent merges build on the previous merged result
      for my $i (1..$#others) {
        $other_m = $game_dir . '/' . $GameFile . '.m' . $others[$i];                
#         $cmd = "perl $Dir_Scripts/StarsMerge.pl $merged_file $other_m $merged_file";                
#         $exit_code = &call_system($cmd, 2);
        # To make this run correctly in the context of TurnMake.sh
#       $cmd = "/usr/bin/env $PERL5LIB perl $Dir_Scripts/StarsMerge.pl $merged_file $other_m $merged_file";
        @cmd = ('/usr/bin/env', $PERL5LIB, 'perl', "$Dir_Scripts/StarsMerge.pl", $merged_file, $other_m, $merged_file);
        $exit_code = system(@cmd);
        $cmd = join(' ', @cmd);   # for the log line below
        &LogOut(100, "MergeFiles: $cmd (exit: $exit_code)", $LogFile);
        if (defined $ENV{'GATEWAY_INTERFACE'}) { 
          print "<br>" . (split(/\//, $merged_file))[-1] . " &lt; " . (split(/\//, $other_m))[-1] . " =&gt; " . (split(/\//, $merged_file))[-1] . "\n";        
        }
      }
    }
  }
}

# sub File_Date {
# 	($file) = @_;
#   	use File::stat;
# 	my $date_array = localtime( (stat $file)[9] );
# 	return $date_array;
# }

sub clean {
	# Clean incoming data and try to make it SQL and directory safe
	my ($data) = @_;
	
	$data =~ s/<(.*?)>//g; # remove HTML tags
	$data =~ s/[<>]//g;    # no < or > at all, so a half-open tag cannot get through
	$data =~ s/\;//g;  # no ;
	$data =~ s/\"//g;  # no "
	$data =~ s/\'//g;  # no '
	$data =~ s/\`//g;  # no `
	#$data =~ s/\.\.//g; # no ..
	$data =~ s/\*//g; # no *
	$data =~ s/\%//g; # no %
	$data =~ s/\x00//g; # no NUL
	# .. goes last, and repeats, because removing something else can create a new ..
	1 while ($data =~ s/\.\.//g);
	return $data;
}

sub DaysToAdd {  
	# Check to see how many days should be added to a turn  Needs $DayFreq and $WeekDay
	# If $Dailytime and $SecOfDay are blank they have no effect
	my($DayFreq, $DayOfWeekToday, $DailyTime, $SecOfDay) = @_;
	my($NextDayOfWeek) = $DayOfWeekToday + 1;
	my($DaysToAdd) = 1;

	# If today is a day of turn generation prior to when a turn should generate
	# then don't advance the day of the week, because it's before the turn
	# should generate on the day of, not after the turn should generate
	my $DailyTimeSecs = $DailyTime * 60 *60;
	if (($SecOfDay < $DailyTimeSecs ) && (substr($DayFreq, $DayOfWeekToday, 1))) { return 0, $DayOfWeekToday; }

	for (my $i=0; $i <7; $i++) { # If loop to prevent runaway of previous while statement so it can't check more than 7 times
		if ($NextDayOfWeek == 7) { $NextDayOfWeek = 0; } # loop back to the beginning of the week if necessary
    	my($Tomorrow) = substr($DayFreq, $NextDayOfWeek, 1); #determine the value 0/1 for the next day
		if ($Tomorrow != 0) { #if a turn should be generated return num days to add
			&LogOut(200,"DaysToAdd: Need to add $DaysToAdd days to turn.",$LogFile);
			return $DaysToAdd, $NextDayOfWeek;
		}
		else { 
			$DaysToAdd++; 
		} 
		# else go to the next day of the week and check again
		$NextDayOfWeek++;
	}
	return 0,0;  # If no days to add were found, which really shouldn't happen
}

sub ValidTurnTime { #Determine whether submitted time is valid to generate a turn
	my($ValidTurnTimeTest, $WhentoTestFor, $Day, $Hour) = @_;	
	&LogOut(100,"ValidTurnTime: $ValidTurnTimeTest, WhentoTestfor: $WhentoTestFor",$LogFile);
	my($Valid) = 'True';
	#Check to see if it's a holiday
# 	if ($GameValues{'ObserveHoliday'} > 0){ 
# 			local($Holiday) = &CheckHolidays($ValidTurnTimeTest, $db);
# 			if ($Holiday eq 'True') { $Valid = 'False'; }
# 	}
	my ($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST, $CSecOfDay) = localtime($ValidTurnTimeTest);
	#Check to see if it's a valid Day
#	my($DayFreq_local) = &ValidFreq($GameValues{'DayFreq'},$CWeekDay);	if (($WhentoTestFor) eq 'Day') {
  my($DayFreq) = &ValidFreq($Day,$CWeekDay);
  if ($DayFreq eq 'False') { $Valid = 'False'; }
	#Check to see if it's a valid hour
	if (($WhentoTestFor) eq 'Hour') {
#		my($HourlyTime_local) = &ValidFreq($GameValues{'HourFreq'},$CHour);
  	my($HourlyTime) = &ValidFreq($Hour,$CHour);
  	if ($HourlyTime eq 'False') { $Valid = 'False'; }
	}
	&LogOut(200,"   ValidTurnTime: Valid = $Valid ",$LogFile);
	return($Valid);
}

sub ValidFreq { #is the hour or day valid
	my($ValuetoCompare, $TimeUnit) = @_;
	if ( substr($ValuetoCompare,$TimeUnit,1) == 0 ) { 
		return('False'); } #If the proposed unit shouldn't be generated on, return false.
	else { return('True');
	}
}

# BUG: Do we really need all the holiday code since it's not enabled (and unlikely to ever be enabled)
sub CheckHolidays { #Check to see if today is a holiday, and return True or False
	my($HolidaytoCheck, $db) = @_;
	&LogOut(100,"CheckHolidays: Checking holidays for $HolidaytoCheck",$LogFile);
	my @Holiday = &LoadHolidays($db); 
	($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST) = localtime($HolidaytoCheck);
	my($LoopHolidays) = 0;
	my($IsHoliday) = 'False';	
	my $Month = $CMonth +1; # Correct for Perl Months
	my $Year = 1900 + $CYear; # Correct for Perl Years
	while (@Holiday[$LoopHolidays]) { #While there are holidays to check
		my $HolidayValues = $Holiday[$LoopHolidays];
		my %value = %$HolidayValues;
#		if ((substr(@Holiday[$LoopHolidays],0,4) == $Year) and (substr(@Holiday[$LoopHolidays],5,2) == $Month) and (substr(@Holiday[$LoopHolidays],8,2) == $CDayofMonth)) { 
		if ((substr($value{'Holiday'},0,4) == $Year) and (substr($value{'Holiday'},5,2) == $Month) and (substr($value{'Holiday'},8,2) == $CDayofMonth)) { 
			&LogOut(50,"CheckHolidays: Woohoo, $value{'Holiday'} is a holiday",$LogFile);			
			$IsHoliday = 'True'; 
			return($IsHoliday); # No need to stick around once we know it's a holiday
		}
		$LoopHolidays++;
	}
	&LogOut(200,"CheckHolidays: IsHoliday = $IsHoliday",$LogFile);
	return($IsHoliday); 
}

sub LoadHolidays { #Load the Holiday Values from the Database
	my ($db) = @_;
  my @Holiday;
	my $HolidayCounter = 0;
	my $sql = 'SELECT Holiday, Holiday_txt, Nationality FROM _Holidays ORDER BY Holiday;';
	if (my $sth = &DB_Call($db,$sql)) {
		# Load all game values into the array
		&LogOut(200,"LoadHolidays...",$LogFile);
    while (my $row = $sth->fetchrow_hashref()) { 
      %HolidayValues = %{$row};
#			(@Holiday[$HolidayCounter], @Holiday_txt[$HolidayCounter], @Nationality[$HolidayCounter]) = $db->Data("Holiday", "Holiday_txt", "Nationality");
#			while ( my ($key, $value) = each(%GameValues) ) { print "$key => $value\n"; }
		  $Holiday[$HolidayCounter] = { %HolidayValues };
		  $HolidayCounter++;
		}
    $sth->finish();
	}
	return @Holiday;
}

sub ShowHolidays {
	my $db = &DB_Open($dsn);
	&LogOut(200, "ShowHolidays running",$LogFile); 
	my @Holiday = &LoadHolidays($db); 
	print "<table>\n";
	for (my $i=0; $i <=$#Holiday; $i++) { 
		my $HolidayValues = $Holiday[$i];
		my %value = %$HolidayValues;
	 		my $valsub = substr($value{'Holiday'}, 0, 10); 
	 		print "<tr>\n";
	 		print "<td>$valsub</td><td>$value{'Holiday_txt'}</td>\n";
	 		print "</tr>\n";
	}
	print "</table>\n";
  &DB_Close($db);
}

sub show_race_block {
  # Displays Race attributes in TotalHost
  my ($RaceFile, $Player) = @_;
  use File::Basename;  # Used to get filename components
  $filename = $RaceFile;
  # Validate that the file exists
  unless (-f $filename) { &LogOut(0,"show_race_block: RaceFile $filename does not exist!", $ErrorLog); }
    
  my @fileBytes = &readFile($filename, 2, $ErrorLog);
  
  # Decrypt the data, block by block
  &displayBlockRace(@fileBytes);
}

sub process_fix {
	# When the Fix scripts run (detecting errors) they need to log somewhere. 
  # And then be available on the display.
  # The warning file is stored as .warnings in the folder for the game
	## The format for each entry is id<tab>epochtime<tab>year<tab>result
	## and stored in chronologic order, newest first
  # Called from upload.pl
	my ($GameFile, $newWarning) = @_;
	my @fixes;
	my $warningfile = $Dir_Games . '/' . $GameFile . '/' . "$GameFile" . '.warnings';
	my $HSTFile = $Dir_Games . '/' . $GameFile . '/' . "$GameFile" . '.hst';
	($Magic, $lidGame, $ver, $HST_Turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($HSTFile);
	if (!(-f $warningfile)) { # If there's no fix file, create one. 
  	#open (OUT_FILE, ">$warningfile") || &LogOut (0,"process_fix: Failed to create $warningfile for $GameFile", $ErrorLog); 
    unless (open (OUT_FILE, '>', $warningfile)) {
      &LogOut (0,"process_fix: Failed to create $warningfile for $GameFile", $ErrorLog);
      return;
    }
  	print OUT_FILE "\n";
  	close(OUT_FILE);
    umask 0002; 
    chmod 0660, $warningfile;
	}

	# Read in the old warnings
	#open (IN_FILE, $warningfile) || &LogOut (0,"process_fix: Failed to read $warningfile for $GameFile", $ErrorLog);
  unless (open (IN_FILE, '<', $warningfile)) {
    &LogOut (0,"process_fix: Failed to read $warningfile for $GameFile", $ErrorLog);
    return;
  }
	@fixes = <IN_FILE>;
	close(IN_FILE);
	# Write out the fixes with the current news at the beginning (So the data is from new to old)
	$warningfile = '>' . $warningfile;
	&LogOut (200,"process_fix: Update .warnings with $newWarning for $GameFile", $ErrorLog);
	#open (OUTFILE, $warningfile) || &LogOut (0,"process_fix: failed to open fix file $warningfile", $ErrorLog);
  unless (open (OUTFILE, $warningfile)) {
    &LogOut (0,"process_fix: failed to open fix file $warningfile", $ErrorLog);
    return;
  }
  # Since these are CSV,
  my @newWarning = split(',', $newWarning);
  foreach my $warning (@newWarning) { 
	  print OUTFILE "Turn:$HST_Turn\t";
	  print OUTFILE localtime() . "\t";
    print OUTFILE "\t$warning\n"; 
  }
  # Now append the old warnings
	print OUTFILE @fixes;
	close (OUTFILE);
}

sub process_game_status {
	# Change the current game state and report such.
	my ($GameFile, $HostName, $state, $userlogin) = @_;
	my $success = 0;
  my %GameValues; 
	my $db = &DB_Open($dsn);
  # Get the information about the game in question
  # Since this can be reached by players (Pause) needs to not filter for $userlogin
#   $sql_local = qq|SELECT * FROM Games WHERE GameFile = \'$GameFile\';|;
# 	if (my $sth = &DB_Call($db,$sql_local)) { 
  $sql_local = qq|SELECT * FROM Games WHERE GameFile = ?;|;
  if (my $sth = &DB_Call($db,$sql_local,$GameFile)) {
    my $row = $sth->fetchrow_hashref(); %GameValues = %{$row}; 
    $sth->finish();
  }
  
  # Secure the changes to game state
  my $state_set = 0;
  my @bind_params;
  unless ($state eq 'Paused-Internet Outage' || $state eq 'Paused-Power Outage' || $state eq 'Paused-Inactive') {
    # BUG if $userlogin is null.
    # No login means no access
    unless ($userlogin) { &DB_Close($db); return 0; }
    unless ($GameValues{'HostName'} eq $userlogin || $userlogin eq $user_admin) {
      #unless ($state eq 'Pause' && $GameValues{'GamePause'}) {
      unless (($state eq 'Pause' || $state eq 'UnPause') && $GameValues{'GamePause'}) {
        &LogOut(0,"process_game_status: $userlogin not authorized for $state on $GameFile", $ErrorLog);
        &DB_Close($db);
        return 0;
      }
    }
  }
  
	if ($state eq 'Pause') {
    if ($GameValues{'HostName'} eq $userlogin || $userlogin eq $user_admin) { # If only the host (or admin) can update the game
      #$sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
      $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ? AND HostName = ? AND GameStatus IN (2,3,5);|;
      @bind_params = ($GameValues{'GameFile'}, $HostName);
      $GameValues{'GameStatus'} = 4; # When used later
      $state_set = 1;
    } elsif ($GameValues{'GamePause'} ) {       # If players are allowed to pause the game
      #$sql = qq|UPDATE Games INNER JOIN GameUsers ON Games.GameFile = GameUsers.GameFile SET Games.GameStatus = 4 WHERE (GameUsers.User_Login=\'$userlogin\' AND Games.GameFile=\'$GameFile\' AND Games.GamePause=1) OR (Games.GameFile=\'$GameFile\') AND (Games.HostName=\'$userlogin\');|;
      #$sql = qq|UPDATE Games INNER JOIN GameUsers ON Games.GameFile = GameUsers.GameFile SET Games.GameStatus = 4 WHERE ((GameUsers.User_Login=\'$userlogin\' AND Games.GameFile=\'$GameFile\' AND Games.GamePause=1) OR (Games.GameFile=\'$GameFile\' AND Games.HostName=\'$userlogin\'));|;
      #$sql = qq|UPDATE Games INNER JOIN GameUsers ON Games.GameFile = GameUsers.GameFile SET Games.GameStatus = 4 WHERE ((GameUsers.User_Login=? AND Games.GameFile=? AND Games.GamePause=1) OR (Games.GameFile=? AND Games.HostName=?));|;
      $sql = qq|UPDATE Games INNER JOIN GameUsers ON Games.GameFile = GameUsers.GameFile SET Games.GameStatus = 4 WHERE ((GameUsers.User_Login=? AND Games.GameFile=? AND Games.GamePause=1) OR (Games.GameFile=? AND Games.HostName=?)) AND Games.GameStatus IN (2,3,5);|;
      @bind_params = ($userlogin, $GameFile, $GameFile, $userlogin);
      $GameValues{'GameStatus'} = 4; # When used later
      $state_set = 1;
    }
  } elsif ($state eq 'UnPause') { 
    # Try to figure out when the next turn is due and update the date so it doesn't just start generating
		($Second, $Minute, $Hour, $DayofMonth, $Month, $Year, $WeekDay, $WeekofMonth, $DayofYear, $IsDST, $CurrentDateSecs) = &GetTime; 
		if ($GameValues{'GameType'} == 1 ) { # Daily game    
      # Pass DailyTime and SecOfDay so DaysToAdd returns 0 when today's slot hasn't passed yet
      my $SecOfDay = ($Minute * 60) + ($Hour * 60 * 60) + $Second;
      # First call: find today or the next valid day, accounting for whether today's time has passed
      ($DaysToAdd1, $NextDayOfWeek) = &DaysToAdd($GameValues{'DayFreq'}, $WeekDay, $GameValues{'DailyTime'}, $SecOfDay);
      # Second call: advance one full interval from there (no time args - always move forward)
      ($DaysToAdd2, $NextDayOfWeek) = &DaysToAdd($GameValues{'DayFreq'}, $NextDayOfWeek);
#       $NewTurn = $CurrentDateSecs + $DaysToAdd1*86400 + $DaysToAdd2*86400 + ($GameValues{'DailyTime'} *60*60);
#       $NewTurn = &FixNextTurnDST($NewTurn, time(), 0);
      # DailyTurnTime handles clock changes, so no FixNextTurnDST afterwards
      $NewTurn = &DailyTurnTime(time(), $DaysToAdd1 + $DaysToAdd2, $GameValues{'DailyTime'});
      
      $GameValues{'GameStatus'} = 2; # So the value is changed if used later before a query.
			#$sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = $NewTurn WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$userlogin\';|;
			#$sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = $NewTurn WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
      $sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = ? WHERE GameFile = ? AND HostName = ? AND GameStatus = 4;|;
      @bind_params = ($NewTurn, $GameValues{'GameFile'}, $HostName);
		} elsif ($GameValues{'GameType'} == 2) { # Hourly game
			# Determine when the next possible time is that turns are due
      # Generate the next turn now + number of hours (sliding)
#       $NewTurn = time() + ($GameValues{'HourlyTime'} *60 *60); 
#       $NewTurn = &FixNextTurnDST($NewTurn, time(), 0);
#       while (&ValidTurnTime($NewTurn,'Day',$GameValues{'DayFreq'}, $GameValues{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + ($GameValues{'HourlyTime'} *60*60); }
#       while (&ValidTurnTime($NewTurn,'Hour',$GameValues{'DayFreq'}, $GameValues{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + 3600; }
      $NewTurn = time() + ($GameValues{'HourlyTime'} *60 *60); 
      #$NewTurn = &FixNextTurnDST($NewTurn, time(), 0);
      # Skip forward an hour at a time (or by the game interval if it is under an hour).
      my $SkipStep = ($GameValues{'HourlyTime'} < 1) ? $GameValues{'HourlyTime'} *60*60 : 3600;
      # Make sure we're generating on a valid day
      while (&ValidTurnTime($NewTurn,'Day',$GameValues{'DayFreq'}, $GameValues{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + $SkipStep; }
      # Make sure we're generating on a valid hour
      while (&ValidTurnTime($NewTurn,'Hour',$GameValues{'DayFreq'}, $GameValues{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + $SkipStep; } 
 
			#$sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = $NewTurn WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
      $sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = ? WHERE GameFile = ? AND HostName = ? AND GameStatus = 4;|;
      @bind_params = ($NewTurn, $GameValues{'GameFile'}, $HostName);
		} else {
      # There really is no time the next turn will be due. Add a day so there's a buffer.
      my $epoch_now = time();
      # Convert epoch time to a DateTime object in the desired time zone
      my $dt = DateTime->from_epoch(epoch => $epoch_now, time_zone => $timezone);      
      $dt->add(days => 1); # Add one day, taking DST into account
      $NewTurn = $dt->epoch();  # Convert back to epoch time
			#$sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = $NewTurn WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
      $sql = qq|UPDATE Games SET GameStatus = 2, NextTurn = ? WHERE GameFile = ? AND HostName = ?  AND GameStatus = 4;|;
      @bind_params = ($NewTurn, $GameValues{'GameFile'}, $HostName);
    }
    $GameValues{'GameStatus'} = 2; # When used later
    $state_set = 1;
    &Make_CHK($GameValues{'GameFile'}); # Rebuild the .chk file in case there's a problem, Unpause
    &updateList($GameValues{'GameFile'}, 1); # Rebuild the List files in case there's a problem, Unpause
  } elsif ($state eq 'Locked') {
   	#$sql = qq|UPDATE Games SET GameStatus = 0 WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
    $sql = qq|UPDATE Games SET GameStatus = 0 WHERE GameFile = ? AND HostName = ?  AND GameStatus = 7;|;
    @bind_params = ($GameValues{'GameFile'}, $HostName);
    $GameValues{'GameStatus'} = 0; # When used later
    $state_set = 1;
    &LogOut(200,$sql,$LogFile);
  } elsif ($state eq 'Unlocked') {
    #$sql = qq|UPDATE Games SET GameStatus = 7 WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
    $sql = qq|UPDATE Games SET GameStatus = 7 WHERE GameFile = ? AND HostName = ? AND GameStatus = 0;|;
    @bind_params = ($GameValues{'GameFile'}, $HostName);
    $GameValues{'GameStatus'} = 7; # When used later
    $state_set = 1;
  } elsif ($state eq 'Launched') {
    #$sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
    $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ? AND HostName = ?  AND GameStatus = 0;|;
    @bind_params = ($GameValues{'GameFile'}, $HostName);
    $GameValues{'GameStatus'} = 4; # When used later
    $state_set = 1;
    &Make_CHK($GameValues{'GameFile'}); # Rebuild the .chk file in case there's a problem. Launched
  } elsif ($state eq 'Ended') {
    #$sql = qq|UPDATE Games SET GameStatus = 9 WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\';|;
    $sql = qq|UPDATE Games SET GameStatus = 9 WHERE GameFile = ? AND HostName = ? AND GameStatus IN (2,3,4);|;
    @bind_params = ($GameValues{'GameFile'}, $HostName);
    $GameValues{'GameStatus'} = 9; # When used later
    $state_set = 1;
    # Back up the last turn. Useful for how movie making works, as it reads the backed up turns
	  if (my $turn = &Game_Backup($GameValues{'GameFile'})) { &LogOut(200,"Ended: Gamefile $GameValues{'GameFile'} Backed up for Turn: $turn",$LogFile); }
    # create the graph of the game score
    &graph_score($GameValues{'GameFile'});
    # Purge all the old Block files: .fleet, .queue, .waypoint, .design, .last, .yr
    use File::Find;
    my $base_path = $Dir_Games . '/' . $GameFile;
    find(sub {
        return if $File::Find::dir eq $base_path;  # Skip root directory
        return unless -f;  # Only process files
        if (/\.(fleet|queue|waypoint|design|last|yr)$/) {
            if (unlink $_) {
                &LogOut(200, "Deleted file: $File::Find::name", $LogFile);
            } else {
                &LogOut(200, "Could not delete $File::Find::name: $!", $ErrorLog);
            }
        }
    }, $base_path);    
  } elsif ($state eq 'Restart') {
    #$sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = \'$GameValues{'GameFile'}\' AND HostName=\'$HostName\' AND GameStatus = 9;|;
    $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ? AND HostName = ? AND GameStatus = 9;|;
    @bind_params = ($GameValues{'GameFile'}, $HostName);
     $GameValues{'GameStatus'} = 4; # When used later
    $state_set = 1;
  # Adding outage detection / Protection
  } elsif ($state eq 'Paused-Internet Outage') {
    #$sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = \'$GameValues{'GameFile'}\' AND (GameStatus = 2 OR GameStatus = 3);|;
    $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ? AND (GameStatus = 2 OR GameStatus = 3);|;
    @bind_params = ($GameValues{'GameFile'});
    $GameValues{'GameStatus'} = 4; # When used later
    $state_set = 1;
  } elsif ($state eq 'Paused-Power Outage') {
    #$sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = \'$GameValues{'GameFile'}\' AND (GameStatus = 2 OR GameStatus = 3);|;
    $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ? AND (GameStatus = 2 OR GameStatus = 3);|;
    @bind_params = ($GameValues{'GameFile'});
    $GameValues{'GameStatus'} = 4; # When used later
    $state_set = 1;
  } elsif ($state eq 'Paused-Inactive') {
    # Only passed from TurnMake.pl (active_game). Like the outage states it skips the host check.
    $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ? AND (GameStatus = 2 OR GameStatus = 3);|;
    @bind_params = ($GameValues{'GameFile'});
    $GameValues{'GameStatus'} = 4; # When used later
    $state_set = 1;
  } else {	&LogOut(100,"process_game_status: for $GameFile failed: $state", $ErrorLog); }
  
#   if ($state_set) {
#   	#if (my $sth = &DB_Call($db,$sql)) { 
#     if (my $sth = &DB_Call($db, $sql, @bind_params)) {
#   		&LogOut(100,"process_game_status: $GameFile set to $state for $sql for $userlogin, $HostName", $LogFile);
#   		$success = 1;
  if ($state_set) {
    if (my $sth = &DB_Call($db, $sql, @bind_params)) {
      # Only a success if a game was actually matched. Otherwise a request that
      # changed nothing still emailed every player.
      my $rows = $sth->rows;
      if ($rows > 0) {
  		  &LogOut(100,"process_game_status: $GameFile set to $state for $sql for $userlogin, $HostName", $LogFile);
  		  $success = 1;
      } else {
        &LogOut(100,"process_game_status: $GameFile NOT changed to $state (no matching game) for $userlogin, $HostName", $ErrorLog);
      }
      $sth->finish(); 
  	} else { 

  		print "<P>Game $GameFile failed to $state\n"; 
  		&LogOut(0, "process_game_status: Game $GameFile failed to $state for $userlogin, $HostName for $sql", $ErrorLog); 
  	}
	  &DB_Close($db);
  }
  
	if ($success) {
	   # Notify all players
		$GameValues{'Subject'} = qq|$GameValues{'GameName'} ($GameValues{'GameFile'}): Status updated to $state|;
		$GameValues{'Message'} = "Game status for $GameValues{'GameName'} ($GameValues{'GameFile'}) has been updated to $state.\n";
    # Customize the message depending on the status change.
    if ($state eq 'Ended') { $GameValues{'GameStatus'} = 9; }
    elsif ($state =~ /^Pause/) { $GameValues{'GameStatus'} = 4; }
    if ($state eq 'Locked') { $GameValues{'Message'}              .= "\nNo new players can join the game.\n"; 
    } elsif ($state eq 'Unlocked') { $GameValues{'Message'}       .= "\nPlayers can again join the game.\n"; 
    } elsif ($state eq 'Pause') { $GameValues{'Message'}          .= "\nAutomated turn generation is suspended.\n"; 
    } elsif ($state eq 'UnPause' && ($GameValues{'GameType'} == 1 || $GameValues{'GameType'} == 2) ) { $GameValues{'Message'} .= "\nAutomated turn generation will renew.\n"; 
    } elsif ($state eq 'Paused-Internet Outage') { $GameValues{'Message'} .= "\nInternet access was lost but is now restored. Automated turn generation was suspended as a safety measure.\n"; 
    } elsif ($state eq 'Paused-Power Outage') { $GameValues{'Message'}    .= "\nPower to the server was lost but is now restored. Automated turn generation was paused as a safety measure. Your host should UnPause the game soon.\n"; 
    } elsif ($state eq 'Paused-Inactive') { $GameValues{'Message'}        .= "\nNo turns have been submitted for $max_inactivity days. Automated turn generation is suspended. Your host can UnPause the game.\n";
    } 
    if ($state eq 'Launched') { # First turn 
      $GameValues{'Message'} .= "\nGames default to Paused on game start to provide time for review prior to automated turn generation. Time to take your first turn! \n";
      $GameValues{'HST_Turn'} = '2400'; # Faster than checking the new file for the turn data
      &Email_Turns($GameFile, \%GameValues, 1); # Attach files to initial turn
    } else { &Email_Turns($GameFile, \%GameValues, 0); }
	} else {
  	&LogOut(0, "Game $GameFile failed success to $state for $userlogin, $HostName for $sql", $ErrorLog); 
  }
  return $success;
}

# A sub function to wrap up the head call, since it's duplicated in LWP::Simple and GGI 
sub lwp_head {
  require LWP::Simple;
  return LWP::Simple::head(@_);
}

# Check if the Internet is up
sub check_internet {
  # Net::Ping requires root privs
  require LWP::Simple;
  my $url = "https://$internet_site";
  if (lwp_head($url)) { return 1; } 
  else { return 0; }
}

# Get the number of consecutive Internet "down" records
sub get_internet_down_count {
  my $count = 0;
  open (OUTFILE, "<$internet_status_log") or return 0;  # Return 0 if file doesn't exist
  while (my $line = <OUTFILE>) {
      chomp($line);
      if ($line =~ /Internet is down/) {  $count++; } 
      else {  $count = 0;  } # Reset if we find an "up" status
  }
  close OUTFILE;
  return $count;
}

# Log the Internet status with a timestamp
sub internet_log_status {
  my ($status) = @_;
  my $timestamp = &GetTimeString;
  open (OUTFILE, '>>', $internet_status_log) or print "Could not open $internet_status_log: $!\n";  # or do { print "Could not open $internet_status_log\n"; &LogOut(0,"Could not open $internet_status_log",$ErrorLog); die; }
  print OUTFILE "$timestamp - $status\n";
  print "$timestamp - $status\n";
  close OUTFILE;
  umask 0002; 
  chmod 0660, $internet_status_log;
}

# Clear the log file (used when Internet comes back up)
sub clear_internet_log {
  open (OUTFILE, ">$internet_status_log") or print "Could not open $internet_status_log: $!\n";
  close OUTFILE;
  umask 0002; 
  chmod 0660, $internet_status_log;
}

# A centralized place to make system calls
sub call_system {
  #my ($call, $delay) = @_;  
  my ($call, $delay, $quiet) = @_;  # $quiet: a non-zero exit is not an error by itself; the caller checks the result
  #my $rand = rand(1); # So we can uniquely ID the start and stop in the log
  my $rand = sprintf('%04x', int(rand(65536)));  # Short random tag to pair the Starting and Ending lines in the log
  #chdir("/home/www-data/.wine/drive_c") or die "Cannot change directory: $!";
  #chdir($WINE_path) or &LogOut(0,"Cannot change directory: $WINE_path",$ErrorLog);
  #$call = "sudo -u $apache_user " . $call;
  # Detect if this is being called from CLI or apache2
  # If running as apache, then it's already user www-data. Otherwise make it www-data
  #if ($ENV{'GATEWAY_INTERFACE'}) {
  if ($ENV{'REQUEST_METHOD'}) {
    &LogOut(400,  "call_system: Running as CGI", $LogFile);
#   } else {
#     $call = "sudo -u $apache_user /usr/bin/env $PERL5LIB " . $call;
#     &LogOut(400, "call_system: Running from CLI",$LogFile);
#   }
#   } else {
#     my $current_user = &get_user();
#     if ($current_user eq $apache_user) {
#       $call = "/usr/bin/env $PERL5LIB " . $call;
#       &LogOut(400, "call_system: Running from CLI already as $apache_user",$LogFile);
#     } else {
#       $call = "sudo -u $apache_user /usr/bin/env $PERL5LIB " . $call;
#       &LogOut(400, "call_system: Running from CLI as $current_user, switching to $apache_user",$LogFile);
#     }
#   } else {
#     $call = "sudo -u $apache_user /usr/bin/env $PERL5LIB " . $call;
#     &LogOut(400, "call_system: Running from CLI",$LogFile);
#   }
  } elsif (&get_user() eq $apache_user) {
    # Already www-data (e.g. TurnMake.sh, cron), so no sudo needed
    $call = "/usr/bin/env $PERL5LIB " . $call;
    &LogOut(400, "call_system: Running from CLI already as $apache_user",$LogFile);
  } else {
    $call = "sudo -u $apache_user /usr/bin/env $PERL5LIB " . $call;
    &LogOut(400, "call_system: Running from CLI",$LogFile);
  }

  &LogOut(400,"call_system: Starting call $rand: $call",$LogFile);

  #system($CheckGame);
  my $exit_status = system($call);
  #if ($exit_status != 0) { &LogOut(0, "call_system: FAILED call $rand: $call, Exit Status: $exit_status (" . ($exit_status >> 8) . ")", $ErrorLog); }
  #if ($exit_status != 0) { &LogOut(0, "call_system: FAILED call $rand: $call, Exit Status: $exit_status (" . ($exit_status >> 8) . ")", $quiet ? $LogFile : $ErrorLog); }
  if ($exit_status != 0 && !$quiet) { &LogOut(0, "call_system: FAILED call $rand: $call, Exit Status: $exit_status (" . ($exit_status >> 8) . ")", $ErrorLog); }
  &LogOut(100, "call_system: Ending call $rand: $call, Delay: $delay, Exit Status: $exit_status", $LogFile); 
	sleep $delay if $delay;
  return $exit_status;
}

# Return the current user context, mostly used for debug
sub get_user {
  my $user_id = $>; # Get effective user ID
  my $user_info = getpwuid($user_id);  # Get user info
  return $user_info;
}

# Graph a games current score
sub graph_score {
  my ($GameFile) = @_;
  use GD;      # for font names
  use GD::Graph::lines;

  my @singularRaceNames;
  my @AllDirs; # The list of all directories
  my $dirname; # individual directory name
  my @data; 

  # Name of the Game (the prefix for the .xy file)
  my $sourcedir = "$Dir_Games/$GameFile";
  unless (-d $sourcedir) { 
    &LogOut(0, "graph_score: Directory $sourcedir does not exist", $ErrorLog);
    return;
  }
  # Where final image will live
  my $graphPath = "$Dir_Graphs/graphs/$GameFile.png";
  unless (-d "$Dir_Graphs/graphs") { mkdir "$Dir_Graphs/graphs" or &LogOut(0, "graph_score: Cannot create $Dir_Graphs/graphs: $!", $ErrorLog); }
  &LogOut(400, "graph_score: graphPath = $graphPath\n", $LogFile);
  # Get all of the years from the backup subdirectories
  # Expectation is folder structure is turn/year
  #opendir(DIRS, $sourcedir) || die("Cannot open $sourcedir"); 
  unless (opendir(DIRS, $sourcedir)) { &LogOut(0, "graph_score: Cannot open $sourcedir: $!", $ErrorLog); return; }
  @AllDirs = readdir(DIRS);
  closedir(DIRS);
  &LogOut(400, "graph_score: sourcedir = $sourcedir", $LogFile);

  # Get the race names, and resource count
  # Loop through all of the directories 
  # On the first pass through, grab the player names
  my $firstPass = 1;
  my %score; 
  my $lastturn;
  my $highscore=0;
  my @turns;
  foreach $dirname (@AllDirs) {
    next if $dirname =~ /^\.\.?$/; # skip . and ..
    if ($dirname =~ /BACKUP/) {  next; }  # Skip the default stars Backup folder(s)
    #unless ($dirname =~ /[0-9][0-9][0-9][0-9]/) {  next; }  # Skip if not a year folder
    unless ($dirname =~ /^\d{4}$/) { next; }
    my $isdir = "$sourcedir/$dirname";
    unless (-d $isdir) { next; } # Skip if the directory is a file
    push @turns, $dirname;
    #opendir (DIR, "$sourcedir/$dirname") or die "can\'t open directory $sourcedir/$dirname\n";
    unless (opendir(DIR, "$sourcedir/$dirname")) { &LogOut(0, "graph_score: Cannot open $sourcedir/$dirname: $!", $ErrorLog); return; }
    while (defined($filename = readdir (DIR))) {
      next if $filename =~ /^\.\.?$/; # skip . and ..
      # Grab the race names from the first .hst file
      if ($firstPass) {
        $firstPass = 0; # Don't do this again
        my $HST = "$sourcedir/$dirname/" . $GameFile . '.hst';
        if (-f $HST) {
          ($singularRaceNames, $score) = &getScores($HST);
          @singularRaceNames = @{$singularRaceNames};
          # print "Singular: @singularRaceNames\n";
        } else { 
          &LogOut(0, "graph_score: .hst file $HST not found", $ErrorLog);
          return;
        }
      }
      # Only for the .m files
      # Score blocks aren't in the .hst File. 
      #if ($filename =~ /^(\w+[\w.-]+\.[Mm]\d{1,2})$/) { 
      if ($filename =~ /^([\w.-]+\.[Mm]\d{1,2})$/) {
        $lastturn = $dirname;
        my $MFile = "$sourcedir/$dirname/$filename";
        my ($singularRaceNames, $score, $player) = &getScores($MFile);
        if ($dirname eq '2400') { $score = 0; }
        #$score{$player}{$turn} = $score;
        $score{$player}{$dirname} = $score;
        if ($score > $highscore) { $highscore = $score; }
      }
    }
    closedir(DIR);
  }
  $highscore = $highscore+1000; # Just makes it graph better. 
  # Determine the race names 
  # Race names must be the Singular
  #@numbers = (1.. scalar @singularRaceNames);
  # Years in order. readdir returns them in no particular order.
  @turns = sort { $a <=> $b } @turns;
  push @data, \@turns; # put turns into data array

  #foreach my $playerId (sort keys %score) {
  foreach my $playerId (sort { $a <=> $b } keys %score) {
    my @pscore;
    # print "Player: $playerId\t";
    #foreach my $turn (sort {$score{$playerId}{$a} <=> $score{$playerId}{$b}} keys %{ $score{$playerId} }) {
    # One value per year, in year order. A year with no .m file for this player
    # (dead player) is undef, which GD::Graph leaves as a gap.
    foreach my $turn (@turns) {
      push @pscore,$score{$playerId}{$turn};
    }

    push @data, \@pscore; # adds each player score array to the data array
  }
#   my $graph = new GD::Graph::lines( );
#   $graph->set(
#           title             => "$GameFile",
  # The movie's player colours (movie_starmapper.pl, Starmapper [colors] player01-16), so each player has the
  # same colour in the score graph as in the movie. %score is keyed by the 0-based player number.
  my @PlayerColors = ('#C0C0C0', '#0000FF', '#FF8C00', '#FF0000', '#00FFFF', '#00FF00', '#FFFF00', '#FFFFFF',
                      '#0000AF', '#008080', '#800080', '#EE82EE', '#FF00FF', '#00E1E1', '#D8BFD8', '#00C3C3');
  my @dclrs = map { $PlayerColors[$_ % 16] } sort { $a <=> $b } keys %score;
  my $graph = new GD::Graph::lines( );
#   $graph->set(
#           title             => "$GameFile",
#           x_label           => 'Year',
#           y_label           => 'Resources',
#           y_max_value       => $highscore,
#           x_tick_number     => 'auto',
#           y_tick_number     => 10,
#           x_all_ticks       => 1,
#           y_all_ticks       => 0,
#           y_label_skip      => 3,
#           y_number_format   => '%d',
#           transparent       => 0,
#           bgclr             => 'white',
#       );

  $graph->set(
    title             => "$GameFile",
    x_label           => 'Year',   
    y_label           => 'Resources',
    y_max_value       => $highscore,
    x_tick_number     => 'auto',
    y_tick_number     => 10,
    x_all_ticks       => 1,
    y_label_skip      => 3,
    y_number_format   => '%d',
    transparent       => 0,
    # Black, like the movie: player 1 is grey and player 8 is white
    bgclr             => 'black',
    fgclr             => 'white',
    textclr           => 'white',
    labelclr          => 'white',
    axislabelclr      => 'white',
    legendclr         => 'white',
    dclrs             => \@dclrs,
  );


  #$graph->set_legend_font(GD::gdFontTiny);
  $graph->set_legend_font(GD::gdTinyFont);
  #$graph->set_legend(@singularRaceNames);
  # One legend name per plotted line, in the same order as the lines and their colours (%score is keyed
  # by the 0-based player number). A game imported from one player's files has only that player's line.
  $graph->set_legend(map { $singularRaceNames[$_] } sort { $a <=> $b } keys %score);

  my $gd = $graph->plot( \@data );
  # No graph if GD::Graph cannot draw one (e.g. a game with no year folders or no scores yet)
  unless ($gd) { &LogOut(0, "graph_score: Cannot plot $GameFile: " . $graph->error, $ErrorLog); return; }
  #open OUT, ">$graphPath" or die "Couldn't open for output: $!";
  unless (open(OUT, ">$graphPath")) { &LogOut(0, "graph_score: Cannot write $graphPath: $!", $ErrorLog); return; }
  binmode(OUT);
  print OUT $gd->png( );
  close OUT;
  &LogOut(200, "graph_score: Graph file created at: $graphPath", $LogFile);
}

sub print_legend {
  my ($num_columns, $player_status, %hash) = @_;
  if (!%hash) { return;  }  
  # num_columns: The number of columns to output
  # player_status: display the _Player Status values
  # hash: the array of status balls
  
  # Start the legend table
  print qq|<table border="0" cellspacing="5" cellpadding="0" style=\"text-align: left; font-size: smaller;\">\n|;
  print qq|<tr><th>Legend:</th></tr>\n|;
  
  my $c = 0;
	print qq|<tr>|;
	foreach my $key (sort keys %hash) { 
#    print qq|<td style=\"padding: 2px; text-align: left; font-size: smaller;\">|;
    print qq|<td>|;
    print qq|<img src=\"$hash{$key}\" alt=\"$key\" style=\"vertical-align: middle;\"> $key|;
    print qq|</td>\n|;
    $c++;
		if ($c/$num_columns == int($c/$num_columns)) { print qq|</tr>\n<tr>|; }
	}
  
  #Add the _Player Status values to the legend
  if ($player_status) {
  print qq|<td><i>TH Idle</i></td>|; 
  $c++; if ($c/$num_columns == int($c/$num_columns)) { print qq|</tr>\n<tr>|; }
  print qq|<td><del style=\"color: red;\">TH Banned</del></td>|;
  $c++; if ($c/$num_columns == int($c/$num_columns)) { print qq|</tr>\n<tr>|; }
  print qq|<td ><del>Inactive (AI)</del></td>|;
  }
  
	print qq|</tr>\n|;
  print qq|</table>\n|;
}

# sub show_schedule {
#   my ($GameType, $HourlyTime, $AsAvailable) = @_;
#   my $schedule;
#   if ($GameType == 4) { $schedule = "Only when all turns are in"; } 
#  	elsif ($GameType == 3) { $schedule = "Manual"; }
#   elsif ($GameType == 1) { $schedule = "Daily"; }
#  	elsif ($GameType == 2) { 
#     if ($HourlyTime >=1) {
#  		  $schedule = "Every $HourlyTime hours"; 
#     } elsif ($HourlyTime < 1) {
#       my $minutes = int(($HourlyTime * 60) + .5);
#       $schedule = "Every $minutes minutes";
#     }
#   }
#   if ($AsAvailable) { $schedule .= " or all turns"; }
# 	$schedule .= "\n";
#   return $schedule // 'No schedule available'; #first use of or if undefined
# }

sub show_schedule {
  my ($GameType, $HourlyTime, $AsAvailable, $DayFreq, $HourFreq, $DailyTime, $brief) = @_;
  my $output = '';
  if ($GameType == 3) { $output .= "Turns generated as required (manually).\n"; }
#  elsif ($GameType == 4) { $output .= "Turns generate only when all turns are in.\n"; }
  elsif ($GameType == 2) {
    if ($HourlyTime > 1) {
      $output .= " Turns generate every $HourlyTime hours";
    } elsif ($HourlyTime == 1) {
      $output .= " Turns generate every hour";
    } elsif ($HourlyTime < 1) {
      my $minutes = int(($HourlyTime * 60) + .5);
      $output .= " Turns generate every $minutes minutes";
    }
    if ($AsAvailable) { $output .= " or when all turns are in"; }
    $output .= ".\n";
    unless ($brief) {
      if ($DayFreq) {
        $output .= "<table border=1><tr>\n";
        for (my $i=0; $i < 7; $i++) { $output .= "<th>$WeekDays[$i]</th>\n"; }
        $output .= "</tr><tr>\n";
        for (my $i=0; $i < 7; $i++) {
          my $day = substr($DayFreq, $i, 1);
          if ($day) { $output .= "<td align=center>Yes</td>\n"; }
          else { $output .= "<td align=center>No</td>\n"; }
        }
        $output .= "</tr></table>\n";
      }
      if ($HourFreq) {
        $output .= "Hours turns can Generate:\n";
        $output .= "<table border=1><tr>\n";
        for (my $i=0; $i <= 23; $i++) {
          if ($i/12 == int($i/12)) { $output .= "</tr><tr>\n"; }
          my $hour = substr($HourFreq, $i, 1);
          if ($hour) { $output .= "<td align=center>$i:00</td>\n"; }
          else { $output .= "<td align=center><strike>$i:00</strike></td>\n"; }
        }
        $output .= "</tr></table>\n";
      }
    }
  } elsif ($GameType == 1) {
    $output .= " Turns generate daily";
    if ($AsAvailable) { $output .= " or when all turns are in"; }
    $output .= ".\n";
    unless ($brief) {
      $output .= "<table border=1><tr>\n";
      for (my $i=0; $i < 7; $i++) { $output .= "<th>$WeekDays[$i]</th>\n"; }
      $output .= "</tr><tr>\n";
      for (my $i=0; $i < 7; $i++) {
        my $day = substr($DayFreq, $i, 1);
        my $gen_time = &fixdate($DailyTime) . ':00';
        if ($day) { $output .= "<td align=center>$gen_time</td>\n"; }
        else { $output .= "<td align=center>-</td>\n"; }
      }
    $output .= "</tr></table>\n";
    }
  } else { $output .= "Unknown game type.\n"; }
  return $output;
}

sub player_status_label {
  my ($PlayerStatus, $CHK_Status, $PlayerID, $CHKLine, $del, $del2) = @_;
  if    ($PlayerStatus == 4)  { print "$del (Idle)$del2"; }
  elsif ($PlayerStatus == 3)  { print "$del (Banned)$del2"; }
  elsif ($PlayerStatus == 2)  { print "$del (Inactive-Housekeeping AI)$del2"; }
  elsif ($PlayerID eq '')     { print "$del (Computer AI)$del2"; }
  if ($CHK_Status eq 'Deceased') { print "$del -Deceased$del2"; }
  if ($CHKLine && $CHKLine =~ /HACKER/) { print '<span style="color: red;"> (HACKED FILE) </span>'; }
}

# sub has_merged {
#   # Folder has .merged files, which are used in team games. 
#     my ($dir) = @_;
#     opendir(my $dh, $dir) or die "Cannot open directory $dir: $!";
#     while (my $file = readdir($dh)) {
#         if ($file =~ /\.merged$/ && -f "$dir/$file") {
#             closedir($dh);
#             return 1;
#         }
#     }
#     closedir($dh);
#     return 0;
# }

sub valid_gamefile {
  # A GameFile is used in file paths and command lines, so it can only ever be
  # letters, numbers, dash and underscore. Games.GameFile is varchar(8).
  my ($GameFile) = @_;
  if (defined($GameFile) && $GameFile =~ /^[A-Za-z0-9_-]{1,8}$/) { return 1; }
  return 0;
}

sub random_token {
  # 40 hex characters that cannot be guessed. Used for password resets and form tokens.
  my $bytes = '';
  if (open(my $fh, '<', '/dev/urandom')) {
    binmode($fh);
    read($fh, $bytes, 32);
    close($fh);
  }
  # Fallback if /dev/urandom is not available (Windows)
  if (length($bytes) < 32) { $bytes .= rand() . time() . $$ . rand() . {}; }
  return Digest::SHA1::sha1_hex($bytes);
}

sub cross_site_request {
  # Returns 1 if the browser says this request was started by a page on another site.
  # Browsers send Origin (or at least Referer) with every form POST.
  my $from = $ENV{'HTTP_ORIGIN'} || $ENV{'HTTP_REFERER'};
  # Neither header: not a browser form (THClient, the Java client, curl)
  unless ($from) { return 0; }
  # The host the page came from must be the host this request was sent to
  if ($from =~ m|^https?://([^/]+)|i && lc($1) eq lc($ENV{'HTTP_HOST'})) { return 0; }
  return 1;
}


sub html_escape {
  # Make a value safe to print inside HTML (body text or a quoted attribute)
  my ($data) = @_;
  if (!defined($data)) { return ''; }
  $data =~ s/&/&amp;/g;
  $data =~ s/</&lt;/g;
  $data =~ s/>/&gt;/g;
  $data =~ s/"/&quot;/g;
  $data =~ s/'/&#39;/g;
  return $data;
}
