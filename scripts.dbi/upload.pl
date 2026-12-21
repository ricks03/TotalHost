#!/usr/bin/perl
# upload.pl
# Receive uploaded files for TotalHost
# Rick Steeves th@corwyn.net
# 120808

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

#use strict;
#use warnings;
use FindBin;
use lib $FindBin::Bin;

use CGI qw/:standard/;
use CGI::Session qw/-ip-match/;
CGI::Session->name('TotalHost');
use File::Basename;
use DBI;
do 'config.pl';
use TotalHost; # eval'd at compile time
use StarStat;  # eval'd at compile time
use StarsBlock;# eval'd at compile time

# 16 player Zip file is 52k, formerly max 25K posts
# Must be larger than all other filze sizes
$CGI::POST_MAX=1024 * 300;  

# Read in the post values and clean them a bit
#foreach my $field (param()) { 	$in{$field} = &clean(param($field)); }
my %in;
foreach my $field (param()) {
  my $value = param($field);  # Get the values for the current parameter in list context
  $in{$field} = clean($value);  # Clean and assign to %in hash
  my $value = param($field);  # Get the values for the current parameter in list context
  # 'File' is the upload file handle. clean() would turn it into a plain string
  # if the name had a character it strips, and the upload would save as empty.
  if ($field eq 'File') { $in{$field} = $value; next; }
  $in{$field} = clean($value);  # Clean and assign to %in hash
}

my($File) = $in{'File'};
my($GameName) = $in{'GameName'};
my($GameFile) = $in{'GameFile'};
# GameFile ends up in file paths and command lines. Nothing else gets past here.
if (defined($GameFile) && $GameFile ne '' && !&valid_gamefile($GameFile)) {
  &LogOut(0,"upload.pl: Invalid GameFile rejected: $GameFile, $ENV{'REMOTE_ADDR'}",$ErrorLog);
  print "Content-type: text/html\n\n";
  print "<html><body>Invalid Game File.</body></html>\n";
  exit;
}
my($NextTurn) = $in{'NextTurn'};
my($GameStatus) = $in{'GameStatus'};
my($User_Login) = $in{'User_Login'};
my($RaceName) = $in{'RaceName'};
my($RaceDescrip) = $in{'RaceDescrip'};
my $err = ''; 
my $sql;
my $client_ip = $ENV{'REMOTE_ADDR'};

my $cgi = CGI->new; # Create the new CGI Session     
my $cookie = $cgi->cookie('TotalHost');  # Get the cookie information
my $session = CGI::Session->load("driver:File", $cookie, {Directory=>"$Dir_Sessions"});
my $sessionid = $session->id;

# make the user values handy and easy to use
my $id = $session->param("userid");
my $userlogin = $session->param("userlogin");

&validate($cgi,$session); # Confirm user or Display error and end.

# Cross-site request protection: uploads must be a POST sent from this site
if ($ENV{'REQUEST_METHOD'} ne 'POST' || &cross_site_request()) {
  &LogOut(0,"upload.pl: Request could not be verified for $userlogin, $client_ip",$ErrorLog);
  print $cgi->header();
  print "<html><body>That upload could not be verified. Go back, reload the page and try again.</body></html>\n";
  exit;
}

#print $cgi->header(); # Create a page header
 
# If there was an uploaded file
use URI::Escape;
sub build_newpage {
  my $safeGameFile = uri_escape($GameFile // '');
  my $safeFile     = uri_escape($in{'File'} // '');
  my $safeName     = uri_escape($in{'Name'} // '');
  my $safeLp       = uri_escape($in{'lp'}   // '');
  my $safeCp       = uri_escape($in{'cp'}   // '');
  my $safeRp       = uri_escape($in{'rp'}   // '');
  #my $safeErr      = uri_escape($err        // '');
  #my $newPage = "$WWW_Scripts/page.pl?GameFile=$safeGameFile&File=$safeFile&Name=$safeName&lp=$safeLp&cp=$safeCp&rp=$safeRp&status=$safeErr";
  # status is appended after ValidateFileUpload sets $err
  #my $newPage = "$WWW_Scripts/page.pl?GameFile=$safeGameFile&File=$safeFile&Name=$safeName&lp=$safeLp&cp=$safeCp&rp=$safeRp&status=";
  my $newPage = "$WWW_Scripts/page.pl?GameFile=$safeGameFile&File=$safeFile&Name=$safeName&lp=$safeLp&cp=$safeCp&rp=$safeRp&status=" . uri_escape($err // '');
  $newPage =~ s/[\r\n]//g;  # belt-and-suspenders
  return $newPage;
}

if ($File) {
  my $valid_file = &ValidateFileUpload($File);
  #$newPage .= uri_escape($err // '');
  my $newPage = &build_newpage();
  # Redirect to newPage, which solves for reloading the page retaking the action.
  # Nothing can print before this or it breaks.
  #  print $cgi->redirect($newPage);  # Doesn't work
#   my $newPage = qq|$WWW_Scripts/page.pl?GameFile=$GameFile&File=$in{'File'}&Name=$in{'Name'}&lp=$in{'lp'}&cp=$in{'cp'}&rp=$in{'rp'}&status=$err|;
#   print "Location: $newPage\n\n";
  print "Location: $newPage\r\n\r\n";
} else { 
  my $newPage = &build_newpage();
  print $cgi->header(); # Create the HTML page header
  #print qq|<meta HTTP-EQUIV="REFRESH" content="2; url=| . $WWW_Scripts . qq|/page.pl?GameFile=$GameFile&File=$in{'File'}&Name=$in{'Name'}&lp=$in{'lp'}&cp=$in{'cp'}&rp=$in{'rp'}&status=$err">|;
  #print qq|<meta HTTP-EQUIV="REFRESH" content="2; url=| . $newPage . qq|">|;
  if ($cgi->cgi_error()) { $err .= "The file is too large to upload (the limit is 300 KB)."; }
  else { $err .= "No file was selected."; }
  print qq|<meta HTTP-EQUIV="REFRESH" content="2; url=| . $newPage . uri_escape($err) . qq|">|;
  print $cgi->start_html;
  #$err .= "$userlogin: File too large or File Name must be provided." ;
  &LogOut(300,$err,$ErrorLog);
  #print $err; 
  print &html_escape($err);
  print $cgi->end_html;
}

###########################################################
sub ValidateFileUpload {
	my ($File) = @_; # Uploaded file
	my $GameValues;          
	# Save the file out so we can do further analysis with it
	my $File_Loc = &Save_File($File); 
	&LogOut(400, "ValidateFileUpload: File_Loc = $File_Loc",$LogFile);
  $File = basename($File);   # Clean up the file name for IE6 which includes path
	# Break the filename into component parts
	my ($file_prefix, $file_player, $file_type, $file_ext) = &FileData ($File); 
	&LogOut(300,"ValidateFileUpload: File type = $file_type",$LogFile); 
	#&LogOut(200, "File Data: $file_prefix, $file_player, $file_type, $file_ext", $LogFile);     In StarStat.pm
	# If it's not the right type of file at all, who cares about anything else; toss it but give the user a vague hint
	unless (&Check_FileType($file_type)) { 
    # Don't give users the file location
    $err .= "Invalid File Type by $userlogin"; 
    &LogOut(0, "Invalid File Type for $File_Loc by $userlogin: $file_type, $file_ext, $client_ip", $ErrorLog); 
    if ($File_Loc && -f $File_Loc) { unlink $File_Loc; } # Don't keep it
    return 0;
  }   
  
	# Race Files
	if ($file_type eq 'r') {
    my $file_size = -s $File_Loc;
    if ($file_size >= 25 * 1024) {
      $err .= "The .r file is too large ($file_size bytes). It must be smaller than 25 KB.";
      &LogOut(0,"ValidateFileUpload: .r file $File_Loc is too large ($file_size bytes) for $userlogin, $client_ip", $ErrorLog);
      if (-f $File_Loc) { unlink $File_Loc or &LogOut(0,"upload: Large .r file, failed to unlink", $ErrorLog); }
      return 0;
    }
    if (length($RaceName) > 50 || length($RaceDescrip) > 50) {
      $err .= "The race name and description can be at most 50 characters each.\n";
      if (-f $File_Loc) { unlink $File_Loc; }
      return 0;
    }
    # Check to make sure the Race Name was entered
    if ($RaceName) {
      # Confirm there's not already a entry with that name
      my $row;
      $sql = qq|SELECT RaceName from Races where RaceName = ? AND User_Login = ?;|;
  		$db=&DB_Open($dsn);
      #$sth = $db->prepare($sql) or die $db->errstr;
      if (my $sth = &DB_Call($db,$sql,$RaceName, $userlogin)) { 
        #$row = $sth->fetchrow_hashref(); %RaceValues = %{$row}; 
        if (my $row = $sth->fetchrow_hashref()) { %RaceValues = %{$row};   }
      }
      &DB_Close($db);
      if ($RaceValues{'RaceName'}) {
  				$err .= "Race Name $RaceName already exists in your profile."; 
  				&LogOut (0,"ValidateFileUpload: Race Name $RaceName already exists in profile for $userlogin: $err, $File_Loc, $client_ip", $ErrorLog);
          if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"Race Name $RaceName already exists in profile, failed to unlink", $ErrorLog); } #user-input cleaned as much as I can. 
          return 0;    
      }
      
      # It has to be a Stars! race file before the race itself can be checked
      my ($rMagic, $rlidGame, $rver, $rturn, $riPlayer, $rdt) = &starstat($File_Loc);
      unless (&Check_Magic($rMagic, $File_Loc) && $rdt == 5) {
        $err .= uc($File) . " is not a Stars! race file.\n";
        if (-f $File_Loc) { unlink $File_Loc; }
        return 0;
      }
      # Check to see if the race file is corrupt
      if (&checkRaceCorrupt($File_Loc)) {
       $err .= 'This race file is corrupt! Caused by making the plural name too short. Recreate the race or fix it with StarsRace.exe !!';
        &LogOut (0, "ValidateFileUpload: Race file $File_Loc corrupt for $userlogin",$ErrorLog);
        if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"Race file $File_Loc corrupt for $userlogin, failed to unlink", $ErrorLog); } #user-input cleaned as much as I can. 
        return 0;
      }   

  		# check the file for valid information
  		my ($Magic, $lidGame, $ver, $turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($File_Loc);
  
      my $checkmagic = &Check_Magic($Magic, $File_Loc);
      my $checkversion = &Check_Version($ver, $File_Loc, $GameVersion);   
  		if ( $checkmagic && $checkversion ) { # If this is indeed a valid Stars file
  			if ( $dt == 5 ) { # If it is a race file
  				# If the file doesn't exist already
          # Read in the user information so we know where to put the race file
          $sql = qq|SELECT * FROM User WHERE User_Login = ?;|;
  				$db = &DB_Open($dsn);
          if (my $sth = &DB_Call($db,$sql, $userlogin)) { 
            my $row = $sth->fetchrow_hashref(); %UserValues = %{$row};  
            $sth->finish();
          }
          &DB_Close($db);
  	      &LogOut(200,"$sql",$SQLLog); 
  
          my $racefiledir = "$Dir_Races/$UserValues{'User_File'}";  
          # If the User Race folder doesn't exist, create it. 
          if (not(-e($racefiledir))) {
            #$call = "mkdir $racefiledir" could be exploited if $racefiledir is manipulated.  Solution: Use mkdir() instead of system() for safer directory creation.
            #my $call = "mkdir $racefiledir";
            #my $exit_code = system($call);  # Where 0 is success
            #my $exit_code = system('mkdir',$racefiledir);  # Where 0 is success
            my $exit_code = (mkdir $racefiledir) ? 0 : 1;  # Where 0 is success
            if ($exit_code) { &LogOut(0,"ValidateFileUpload: Failed to create Race Directory, $racefiledir, $client_ip",$ErrorLog); }
            #unless (mkdir $racefiledir) { &LogOut(0,"ValidateFileUpload: Failed to create Race Directory $racefiledir",$ErrorLog); }
          }
          #write out the race name to where it is supposed to go.
          $File = lc($File);
          # Store every race under a random 8.3 name (keeping its .rN extension), so uploads
          # never collide. 8.3 because 2.6jrc4 is 16-bit and gets the race path through WINE.
          if ($File =~ /(\.r\d+)$/) {
            my $ext = $1;
            my @chars = ('a'..'z', '0'..'9');
            my $try;
            do { $try = join('', map { $chars[int(rand(@chars))] } 1..8) . $ext; } while (-f "$racefiledir/$try");
            $File = $try;
          }

   		    my $Race_Destination = "$racefiledir/$File"; 
   				if (not(-f $Race_Destination)) { #if the file does not already exist
						if (&Move_Race($File_Loc, $Race_Destination)) { # move the race to its final location
							&LogOut(200,"ValidateFileUpload: $File $File_Loc moved to $Race_Destination for $userlogin: $err", $LogFile);
        			# Add the new race to the database
    					$db = &DB_Open($dsn);
    					#$sql = qq|INSERT INTO Races (RaceName, RaceFile, User_Login, RaceDescrip, User_File) VALUES ('$RaceName', '$File', '$userlogin', '$RaceDescrip', '$UserValues{'User_File'}');|;
    					$sql = qq|INSERT INTO Races (RaceName, RaceFile, User_Login, RaceDescrip, User_File) VALUES (?, ?, ?, ?,?);|;
      				if (my $sth = &DB_Call($db,$sql,$RaceName, $File, $userlogin, $RaceDescrip, $UserValues{'User_File'})) { # If the SQL query is not a failure
      					#$err .= "Database updated"; # This causes a crash. No idea why
      					&LogOut(200, "ValidateFileUpload: Race Database Updated for User: $userlogin, File: $File, $err",$LogFile);
                $sth->finish();
                $err .= "Race File $File Uploaded.\n";

#     					} else {
#     						$err .= "File $File failed to insert into database. Had you entered a race name?";
#     						&LogOut(0,"ValidateFileUpload: Failed to insert $File into database for $userlogin: $err, $client_ip", $ErrorLog);
#               }
    					} else {
    						$err .= "File $File failed to insert into database. Had you entered a race name?";
    						&LogOut(0,"ValidateFileUpload: Failed to insert $File into database for $userlogin: $err, $client_ip", $ErrorLog);
              # Don't leave a file with no race behind it
              if (-f $Race_Destination) { unlink $Race_Destination; }
              }
    					&DB_Close($db);
							return ($err =~ /Uploaded/) ? 1 : 0; # return valid if the file uplaoded, not if it didn't 
						} else { 
							$err .= "RaceFile $File failed to move/upload\n"; 
							&LogOut(0,"ValidateFileUpload: Race file $File_Loc failed to move to $Race_Destination for $userlogin: $err", $ErrorLog);
              if (-f $File_Loc ) { unlink $File_Loc; &LogOut(0,"Race file $File_Loc unlinked: $err", $ErrorLog);} #user-input cleaned as much as I can. 
              return 0;
						}
  				} else {
  					$err .= "Race File: $File already exists. Delete the race that uses that file (or rename the file you are uploading) and try again!";
            if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"Race File: $File already exists, failed to unlink", $ErrorLog); }  # Delete the temp file
  					&LogOut(0, "ValidateFileUpload: Race File: $File $File_Loc already exists at $Race_Destination: $err, $client_ip", $ErrorLog); 
  					return 0; 
  				}
  			} else { 
  				$err .= uc($File) . " not a valid Race ( .r1 ) file."; 
          &LogOut (0, "ValidateFileUpload: Invalid Race (.r1) File: Deleted $File_Loc for $userlogin",$ErrorLog);
          if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"Invalid Race (.r1) File, failed to unlink", $ErrorLog); } #user-input cleaned as much as I can. 
  				return 0; 
  			}
  		} else {
  			$err .= "Failed Race File upload of $File by $userlogin";
  			&LogOut(0, "ValidateFileUpload: Invalid race file upload of $File_Loc by $userlogin. CheckMagic: $checkmagic, CheckVersion: $checkversion: $err, $client_ip", $ErrorLog);
        if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"Invalid race file upload of $File_Loc by $userlogin, failed to unlink", $ErrorLog); } #user-input cleaned as much as I can. 
  			return 0;
  		}
    } else {
       $err .= 'You must enter a Race Name for your race (this field is independent of the name in the file). Try Again!';
       &LogOut(0, "Upload: No race name entered for $userlogin, $client_ip",$ErrorLog);
       if ($File_Loc && -f $File_Loc) { unlink $File_Loc; } # Don't keep it
       return 0;
    }
	} elsif ($file_type eq 'x') { # A turn file
    my $file_size = -s $File_Loc;
    if ($file_size >= 250 * 1024) {
      $err .= "The .x file is too large ($file_size bytes). It must be smaller than 250 KB.";
      &LogOut(0,"ValidateFileUpload: .x file $File_Loc is too large ($file_size bytes) for $userlogin, $client_ip", $ErrorLog);
      if (-f $File_Loc) { unlink $File_Loc or &LogOut(0,"upload: Large .x file, failed to unlink", $ErrorLog); }
      return 0;
    }
 		my ($Magic, $lidGame, $ver, $turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($File_Loc);
    my $errSerial;
 
    # Get the Stars! version this game was created with
    my $GameVersion = &Game_Version($file_prefix);
#     my $GameStatusNow = '';
#     my $db = &DB_Open($dsn);
#     if (my $sth = &DB_Call($db, qq|SELECT GameStatus FROM Games WHERE GameFile = ?;|, $file_prefix)) {
#         ($GameStatusNow) = $sth->fetchrow_array(); $sth->finish(); 
#     }
#     &DB_Close($db); 
    my $GameStatusNow = '';
    my $PlayerStatusNow = '';
    my $db = &DB_Open($dsn);
    if (my $sth = &DB_Call($db, qq|SELECT GameStatus FROM Games WHERE GameFile = ?;|, $file_prefix)) {
        ($GameStatusNow) = $sth->fetchrow_array(); $sth->finish();
    }
    if (my $sth = &DB_Call($db, qq|SELECT PlayerStatus FROM GameUsers WHERE GameFile = ? AND PlayerID = ?;|, $file_prefix, $iPlayer)) {
        ($PlayerStatusNow) = $sth->fetchrow_array(); $sth->finish();
    }
    &DB_Close($db);
    
		&LogOut(300,"ValidateFileUpload: DTS2: $Magic, $lidGame, $ver, $turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware, $client_ip", $LogFile);
    # Validate the .x file
	  # DT: 'Universe Definition (.xy) File', 'Player Log (.x) File', 'Host (.h) File', 'Player Turn (.m) File', 'Player History (.h) File', 'Race Definition (.r) File', 'Unknown (??) File'
    # $err results will display at the top of the game page when it refreshes, comma-delimited
    if ($dt != 1)                                   { $err .= 'Not a Stars! .x file'; &LogOut(0,"ValidateFileUpload: Invalid .x file dt = $dt, $File_Loc for $userlogin, $client_ip",$ErrorLog); }
    elsif (!(&Check_Magic($Magic, $File_Loc)))      { $err .= "Invalid Magic $Magic"; &LogOut(0,"ValidateFileUpload: Invalid Magic $Magic, $File_Loc for $userlogin, $client_ip",$ErrorLog); }
    elsif (!(&Check_GameFile($file_prefix)))        { $err .= "Invalid Game File $file_prefix"; &LogOut(0,"ValidateFileUpload: Invalid game file $file_prefix for $userlogin, $client_ip",$ErrorLog); }
    elsif (!(&Check_Version($ver, $File_Loc, $GameVersion)))      { $err .= "Wrong Stars! version $ver (this game uses $GameVersion)"; &LogOut(0,"ValidateFileUpload: Invalid version $ver, $File_Loc for $userlogin, $client_ip",$ErrorLog); }
    elsif ($GameStatusNow == 9)                     { $err .= 'This game has finished'; &LogOut(100,"ValidateFileUpload: Turn for finished game $file_prefix from $userlogin, $client_ip",$ErrorLog); }
    elsif ($PlayerStatusNow == 2)                   { $err .= 'This player is Inactive and played by the AI'; &LogOut(100,"ValidateFileUpload: Turn for Inactive player $iPlayer in $file_prefix from $userlogin, $client_ip",$ErrorLog); }
    # Check_Player checks the extension of the file against the starstat value of the player
  	elsif (!(&Check_Player($file_player,$iPlayer))) { $err .= 'Invalid Player ID'; &LogOut(0,"ValidateFileUpload: Invalid Player ID Turn file $File $File_Loc for $userlogin, $client_ip",$ErrorLog); }
    # Check_Turn validates that this file is for the correct turn.
		elsif (!(&Check_Turn($file_prefix, $turn)))     { $err .= "Wrong Year! ($turn)"; &LogOut(0,"ValidateFileUpload: Invalid Year Turn file $File $File_Loc for $userlogin, $client_ip",$ErrorLog);}
    # Check_GameID validates that the file is the correct file ID fo rthis game
		elsif (!(&Check_GameID($file_prefix, $lidGame))) { $err .= 'Wrong Game ID!'; &LogOut(0,"ValidateFileUpload: Invalid Game ID $file_prefix, $lidGame $File_Loc $File for $userlogin, $client_ip",$ErrorLog); }
    # Check_User validates that this user is the correct user for this turn
		#elsif (!(&Check_User($file_prefix, $userlogin, $iPlayer)))  { $err .= "Wrong User!"; &LogOut(0,"ValidateFileUpload: Invalid User $file_prefix, $file_player,$iPlayer $File_Loc $File for $userlogin, $client_ip",$ErrorLog); }
    elsif ($userlogin ne $user_admin && !(&Check_User($file_prefix, $userlogin, $iPlayer)))  { $err .= "Wrong User!"; &LogOut(0,"ValidateFileUpload: Invalid User $file_prefix, $file_player,$iPlayer $File_Loc $File for $userlogin, $client_ip",$ErrorLog); }
    # Check that the turn won't trigger a serial/hardware conflict
		elsif ($errSerial = &checkSerials($File_Loc))   { $err .= "$errSerial"; &LogOut(0,"ValidateFileUpload: Serial/hardware error $err $File_Loc for $userlogin, $client_ip",$ErrorLog); }

    # If any critical errors have been reported, error. Delete the file.
    if ($err) { 
      &LogOut(0, "ValidateFileUpload: Error $err, $client_ip", $ErrorLog); 
      # Pass the results to $err for display
      $err = 	$File . " not a valid .x[n] file: $err. DISCARDING FILE"; 
      if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"Not a valid .x[n] file, failed to unlink", $ErrorLog); } #user-input cleaned as much as I can. 
      return 0; 
    } else {&LogOut(300, "ValidateFileUpload: No errors for $in{'GameFile'}", $LogFile); }
    
    # Unless there was an error, move the file to the game folder
    unless ($err) { 
			# Do whatever you would do with a valid change (.x) file
			if (&Move_Turn($File, $file_prefix)) {
        my $makeCHKrun = 0; # Let's not run MakeCHK more than we have to
				$db = &DB_Open($dsn);
				# update the Last Submitted Field
				$sql = qq|UPDATE Games INNER JOIN GameUsers ON (Games.GameFile = GameUsers.GameFile) AND (Games.GameFile = GameUsers.GameFile) SET GameUsers.LastSubmitted = | . time() . qq| WHERE GameUsers.GameFile= ? AND GameUsers.User_Login= ?;|;
				if (my $sth = &DB_Call($db, $sql, $file_prefix,$userlogin)) {
					&LogOut(200, "ValidateFileUpload: Last Submitted updated for $File, $File_Loc, $file_prefix for $userlogin, $client_ip", $LogFile);
          $sth->finish();
				} else {
					&LogOut(200, "ValidateFileUpload: Last Submitted update FAILED $File, $File_Loc, in $file_prefix for $userlogin, $client_ip", $ErrorLog); 
				}
        
   			$sql = qq|SELECT * FROM Games WHERE GameFile = ?;|;				
        if (my $sth = &DB_Call($db,$sql, $file_prefix)) { # Load game values into the array
          my $row = $sth->fetchrow_hashref(); %GameValues = %{$row}; 
          $sth->finish();
        } # Should return only one value
				&DB_Close($db);
        
        # Now that the file is legit, fix anything else wrong with it.
        # Check (and potentially fix) the .x file for known Stars! exploits
        # Requires List files (.fleet, .queue, etc)
        my $warning; 
        if ($fixFiles && $GameValues{'Exploit'} == 1) { 
          &LogOut(300, "ValidateFileUpload: fixFiles: $fixFiles, $File_Loc, $client_ip", $LogFile); 
          #my $gameDir = "$Dir_Games/$GameFile";
          my $gameDir = "$Dir_Games/$file_prefix";
          $warning = &StarsFix($gameDir, "$gameDir/$file_prefix.$file_ext", $turn);
          &LogOut(200, "ValidateFileUpload: $gameDir, $warning, $client_ip", $LogFile); 
          if ($warning) {
            # Append any errors from the Fix to the display
            $err .= $warning;
            # Append the error(s) to the .warnings file
            &process_fix($file_prefix, "$warning");
            &LogOut(0, "ValidateFileUpload: fixFiles $fixFiles, $err, $turn, $File_Loc, $client_ip", $ErrorLog);
          }
        }
 
        #&Make_CHK($GameFile); # Once the .x file is uploaded, update the .chk file
        #my $turnsMissing = &Turns_Missing($GameFile); # Updates .chk file and checks if all turns are in. Runs MakeCHK.
        my $turnsMissing = &Turns_Missing($file_prefix); # Updates .chk file and checks if all turns are in. Runs MakeCHK.

        # If the game is AsAvailable, check to see if all Turns are in and whether we should generate. 
        #if ($GameValues{'AsAvailable'} == 1 ) { # Don't immediately generate As Available if the file generated warnings
        # Don't immediately generate As Available if the file generated warnings
        my $is_cgi = defined $ENV{'GATEWAY_INTERFACE'}; # Check to see if this is called from the web server to protect TurnMake.pl
        if ($GameValues{'AsAvailable'} == 1 && !$turnsMissing && $is_cgi) { # Don't generate unless all turns are in
          if ($warning) {
            $err .= "Not immediately generating As Available game $file_prefix due to Warnings. Will generate on next turn check interval however.\n";
            &LogOut(100, "ValidateFileUpload: AsAvailable $err for $GameFile $userlogin", $LogFile);
          } else {
            # Run TurnMake for the game. TurnMake will handle for emails, .chk file, etc.
            #my $MakeTurn = "perl -I $Dir_Scripts $Dir_Scripts/TurnMake.pl $GameFile >/dev/null";
#             my $MakeTurn = "$PerlLocation -I $Dir_Scripts $Dir_Scripts/TurnMake.pl $GameFile >/dev/null";
#             &LogOut(100, "ValidateFileUpload: Calling system for $MakeTurn", $LogFile);
#             #chdir($WINE_path) or &LogOut(0,"Cannot change directory: $WINE_path",$ErrorLog);
#             my $exit_status = system($MakeTurn); # Starting system with 1 makes it launch asynchronously, in case Stars! hangs
            # List form, so nothing in $file_prefix can be read as a shell command.
            # Use the game from the validated file name, not the form value.
            my @MakeTurn = ($PerlLocation, '-I', $Dir_Scripts, "$Dir_Scripts/TurnMake.pl", $file_prefix);
            my $MakeTurn = join(' ', @MakeTurn); # for the log lines
            &LogOut(100, "ValidateFileUpload: Calling system for $MakeTurn", $LogFile);
            # There's a recursion problem when calling TurnMake using call_system, because then TurnMake calls TurnMake.
            # Don't need to use sudo, because this is being called by apache2, running as www-data
            # TurnMake prints progress. Send that to /dev/null or it breaks the redirect header.
            open(my $oldout, '>&', \*STDOUT);
            open(STDOUT, '>', '/dev/null');
            my $exit_status = system(@MakeTurn);
            open(STDOUT, '>&', $oldout);
            close($oldout);

            #if ($exit_status > 0) { $makeCHKrun = 1; }  # Since TurnMake.pl could run Make_CHK, no need to run it twice
            &LogOut(0, "ValidateFileUpload: Ending call: $MakeTurn, Exit Status: $exit_status", $LogFile); 
          	#sleep 2; # Stars is slow
          }
        }  else { # Update the .chk file if it's not an as available game where TurnMake handles it. 
          #&Make_CHK($GameFile); # Once the .x file is uploaded, update the .chk file
        }

        # It's not running Make_CHK when AsAvailable but it will be run on TurnMake
        ###. This could mean running it twice, but at least it will run
        ### Make_CHK runs when the .x uploads, and when TurnMake generates a turn.
        ### if  ($makeCHKrun != 256 ) { &Make_CHK($file_prefix); } # Only run if we haven't already, 256 is running Stars!, 1 is Turns Missing
				return 1; 
			} else { 
        # If the file failed to move, report and remove. 
        $err .= "File failed to move!\n";
				&LogOut(0,"ValidateFileUpload: File $File $File_Loc, $file_prefix failed to move for $userlogin, $client_ip",$ErrorLog);
        if (-f $File_Loc ) { unlink $File_Loc or &LogOut(0,"File $File $File_Loc, $file_prefix failed to move for $userlogin, failed to unlink", $ErrorLog);} #user-input cleaned as much as I can. 
        return 0;
			}
		}
	# Zip files
	} elsif ($file_type eq 'z') {  # Check_Filetype checks the first letter
    # A zip can only be uploaded by the host (or admin), into a game that is still being created (GameStatus 6) and has no host file yet.
    my %ZipGame;
    $db = &DB_Open($dsn);
    $sql = qq|SELECT GameFile, HostName, GameStatus FROM Games WHERE GameFile = ?;|;
    if (my $sth = &DB_Call($db,$sql,$GameFile)) {
      if (my $row = $sth->fetchrow_hashref()) { %ZipGame = %{$row}; }
      $sth->finish();
    }
    &DB_Close($db);
    my $zip_hst = "$Dir_Games/$GameFile/$GameFile.hst";
    unless ($ZipGame{'GameFile'} && $ZipGame{'GameFile'} eq $GameFile
            && ($ZipGame{'HostName'} eq $userlogin || $userlogin eq $user_admin)
            && $ZipGame{'GameStatus'} == 6 && !(-f $zip_hst)) {
      $err .= 'You can only upload a zip file to a game you are creating.';
      &LogOut(0,"ValidateFileUpload: Unauthorized zip upload to $GameFile by $userlogin, $client_ip",$ErrorLog);
      if (-f $File_Loc) { unlink $File_Loc or &LogOut(0,"upload: Unauthorized zip, failed to unlink", $ErrorLog); }
      return 0;
    }
  
		# Extract Zip files and check all the files inside
    use Archive::Zip qw( :ERROR_CODES ); # Used for zip/compression. Imports AZ_OK   
    # Path to the zip file and the destination directory
    my $zip_file = $File_Loc;
    my $final_destination_dir = $Dir_Games . "/$GameFile";
    my $all_files_valid = 1; # Initialize a flag to track if all files pass validation    
    my @extracted_files; # Store extracted files for later copying  
    my $xy_present = 0;
    my $hst_present = 0;
    my @CHK; 
    my $GameVersion = &Game_Version($GameFile); # All files in the zip must match the game's version
    my $ZipVersion = '';  # The version of the files in the zip. They must all match each other.
        
    my $file_size = -s $zip_file; # Get the size in bytes and don't unzip if it's too big
    # 16-player, zipped, is 40k in 2400, 52k in 2401 (with no turns submitted)
    if ($file_size >= 200 * 1024) { 
      $err .= "The zip file is too large ($file_size bytes). It must be smaller than 200 KB.\n";
      &LogOut(0,"The zip file $zip_file is too large ($file_size bytes). It must be smaller than 200 KB.", $ErrorLog); 
      $all_files_valid = 0;
    } 
    
    #my $zip = Archive::Zip->new($zip_file);
    my $zip = $all_files_valid ? Archive::Zip->new($zip_file) : undef;
    if ($all_files_valid && !$zip) { # Open the zip file
      #$err .=  "Cannot read Zip file: $!";
      $err .=  "That is not a zip file Stars! TotalHost can read.\n";
      &LogOut(100,"Cannot read $zip_file: $!", $ErrorLog);  
      $all_files_valid = 0;
    } elsif ($zip) { 
      # Check for subdirectories in the zip file
      foreach my $member ($zip->members()) {
        #if ($member->isDirectory()) {
        if ($member->isDirectory() || $member->fileName() =~ m{[/\\]}) {
          $err .= "Files in the zip cannot be inside folders.\n";
          &LogOut(100, "Files in the zip cannot be inside folders.", $ErrorLog); 
          $all_files_valid = 0;
          last;
        } 
      } 
        
      my @members = $zip->members();
      foreach my $member (@members) {  
        # Extract the file to the extraction directory
        my $file_name = $member->fileName();
        my $extracted_path = "$Dir_Upload/$file_name";
        
        # Prevent extraction of files outside the intended directory
        #if ($file_name =~ /\.\.|^\//) {
        if ($file_name =~ m{(^|/|\\)\.\.(/|\\|$)} || $file_name =~ m{^[/\\]}) {
            $err .= "Unsafe file $file_name. ";
            &LogOut (0,"Skipping potentially unsafe file: $file_name", $ErrorLog);
            $all_files_valid = 0;
            next;
        }
        
        #$member->extractToFileNamed($extracted_path);
        #if (!$member) {
        my $status = $member->extractToFileNamed($extracted_path);
        if ($status != AZ_OK) {
          $err .= "Failed to extract $file_name: $!";
          &LogOut(100,"Failed to extract $file_name: $!",$ErrorLog);
          $all_files_valid = 0;
          next;
        } 
        # Check if the file has a valid extension
        my $valid_extensions = qr/\.((m\d{1,2})|xy|hst)$/i; # .m1 to .m99, .xy, or .hst
        unless ($file_name =~ $valid_extensions) { 
          $err .= "Invalid file extension for '$file_name'. Must be .m[n] .xy or .hst. ";
          &LogOut (0,"Invalid file extension for '$file_name'. Must be .m[n] .xy or .hst. ", $ErrorLog); 
          $all_files_valid = 0;
          next;
        }      
        my ($base, $dir, $ext) = fileparse($file_name, qr/\.[^.]*/); # Extract file extension
        $ext = lc($ext);  # Lower-case the extension   
        if ($ext =~ /xy/) { $xy_present = 1; }
        if ($ext =~ /hst/) { $hst_present = 1; }
        
        # Rename the file to the specified base name with its extension
        my $new_file_path = "$Dir_Upload/$GameFile$ext";
        
        # Rename if necessary
        if (!rename($extracted_path, $new_file_path)) { 
          $err .= "Failed to rename $file_name: $!";
          &LogOut(100,"Failed to rename $extracted_path to $new_file_path: $!", $ErrorLog);
          $all_files_valid = 0;  
          next;
        } 
        $extracted_path = $new_file_path;  # Update the path after renaming
        &LogOut(100,"Renamed $file_name to $GameFile$ext",$ErrorLog); 
    
        # Run validations using starstat and Check_Magic/Check_Version
        # BUG: this should run against each file?
        my ($Magic, $lidGame, $ver, $turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($extracted_path);
        my $checkmagic = &Check_Magic($Magic, $extracted_path);
        my $checkversion;
        $checkversion = &Check_Version($ver, $extracted_path, $GameVersion);
        if ($ZipVersion eq '') {
          $checkversion = &Check_Version($ver, $extracted_path);
          $ZipVersion = $ver if $checkversion;
        } else {
          $checkversion = &Check_Version($ver, $extracted_path, $ZipVersion);
        }
       
        # If any file fails validation, stop processing
        unless ($checkmagic && $checkversion) {
          #$err .= "Validation failed for file: $file_name" . ($checkversion ? '' : " (Stars! version $ver. This game uses $GameVersion)") . '. ';   
          $err .= "Validation failed for file: $file_name" . (!$checkmagic ? ' (not a Stars! file)' : $checkversion ? '' : " (Stars! version $ver does not match the other files)") . ".\n";     
          &LogOut(100, "Validation failed for file: $file_name", $ErrorLog);
          $all_files_valid = 0;
          next;
        }
        # Keep track of the extracted files
        push @extracted_files, $extracted_path if $checkmagic && $checkversion;
      }  
    }
    
    if ($all_files_valid) { 
      if (!$xy_present) { $err .= 'No .xy file present. '; $all_files_valid = 0; }
      if (!$hst_present) { $err .= 'No .hst file present. '; $all_files_valid = 0; }
      
      # some additional varification
     if (scalar(@extracted_files) < 3 || scalar(@extracted_files) > 18) {
        $err .= 'Invalid number of files in zip (must be one .xy, one .hst, and 1-16 .m files). ';
        $all_files_valid = 0;
      }
    }
    
    # BUG: (not really). Trim all the .m files to single turn if they need trimming 
    
    # If all files passed validation, copy them to the final destination   
    if ($all_files_valid) { 
      # Ensure the final destination directory exists
      if (!-d $final_destination_dir) { # Check if directory doesn't exist
        if (!mkdir $final_destination_dir) {
          $err .= 'Failed to create final destination directory. ';
          $all_files_valid = 0;
          &LogOut(100, "Failed to create directory $final_destination_dir: $!", $ErrorLog);
          #exit 1; # Exit the script if directory creation fails
        } 
        &LogOut(100, "Created directory: $final_destination_dir", $ErrorLog);
      } 
      foreach my $file (@extracted_files) {
        my $destination_path = "$final_destination_dir/" . basename($file);
        if (!copy($file, $destination_path)) { 
          $err .= 'Failed to copy file to destination. ';
          $all_files_valid = 0;
          &LogOut(100, "Failed to copy $file to $destination_path: $!", $ErrorLog);
          next;
        } 
        # Set permissions to 660
        if (!chmod 0660, $destination_path) { 
          $err .= 'Failed to set permissions for destination path. ';
          $all_files_valid = 0;
          &LogOut(100,"Failed to set permissions for $destination_path: $!", $ErrorLog);
        } 
      }
    }
    
    if ($all_files_valid) { 
      &LogOut(200, "Zip File: All files have been validated, unzipped, renamed (if needed), and copied to $final_destination_dir for ID: $id, GameFile: $GameFile", $LogFile);
      if ($ZipVersion && $ZipVersion ne $GameVersion) {
        # 2.6k fixed the exploits and file leaks, so those options are switched off for it (as Edit Game does)
        my $sql = ($ZipVersion eq '2.6k') 
          ? qq|UPDATE Games SET GameVersion = ?, Exploit = 0, Sanitize = 0 WHERE GameFile = ? AND GameStatus = 6;|
          : qq|UPDATE Games SET GameVersion = ? WHERE GameFile = ? AND GameStatus = 6;|;
        my $db = &DB_Open($dsn);
        if (my $sth = &DB_Call($db, $sql, $ZipVersion, $GameFile)) { $sth->finish(); }
        &DB_Close($db);
        &LogOut(100, "ValidateFileUpload: Zip game $GameFile set to version $ZipVersion (was $GameVersion)", $LogFile);
      }

      # Get the values from the CHK file
      @CHK = &Read_CHK($GameFile);
      if (!&Valid_CHK($GameFile)) {
        $err .= "CHK Fail generated an error for $GameFile. Please contact $mail_from.";
        $all_files_valid = 0;
        &LogOut(0,"ValidateFileUpload: CHK File not valid for $GameFile",$ErrorLog);
      }
    }  
    if ($all_files_valid) {
      # The game takes the version of the uploaded files
      
      &Make_Zip_Game($id, $GameFile, @CHK);
      $err .= "Game uploaded.\n";
      $err .= "Use Replace Player to assign each Player ID to the right User.\n";

      # Redirect the UI to the Replace Player Player UI
      $in{'lp'} = 'game';
      $in{'cp'} = 'Replace Player';  
      $in{'rp'} = 'games_new';
    } else {  # If the zip failed to upload, remove the partially-created game.
      &LogOut(0,"ValidateFileUpload: Zip failed for $GameFile: $err",$ErrorLog);
      $db = &DB_Open($dsn);
      #$sql = qq|DELETE FROM Games WHERE GameFile = ?;|;
      # Only ever remove a game that is still being created
      $sql = qq|DELETE FROM Games WHERE GameFile = ? AND GameStatus = 6;|;

      if (my $sth = &DB_Call($db,$sql,$GameFile)) { $sth->finish(); }
      &DB_Close($db);
      &LogOut(0,"ValidateFileUpload: Deleted Game $GameFile from DB: $err",$ErrorLog);
      
      if (-d $final_destination_dir) { # Remove any moved game files
        foreach my $file (glob("$final_destination_dir/*")) {
          unlink $file or &LogOut(0,"ValidateFileUpload: Failed to delete $file: $!", $ErrorLog);
        }
        rmdir $final_destination_dir or &LogOut(0,"ValidateFileUpload: Failed to remove directory $final_destination_dir: $!", $ErrorLog);
        &LogOut(0,"ValidateFileUpload: Removed game directory $final_destination_dir: $err", $ErrorLog);
      }      
      
      $err .= 'One or more files failed validation. No files were copied. ';
      $err .= "Game $GameFile has been removed. Please try again.";
      # Redirect to the create game page
      $in{'lp'} = 'game';
      $in{'cp'} = 'create_game';
      $in{'rp'} = '';
      &LogOut(200,"One or more files failed validation. No files were copied, $err", $ErrorLog);
      # Remove everything this upload left in the upload folder
      foreach my $file (@all_extracted) { if (-f $file) { unlink $file; } }
      if (-f $zip_file) { unlink $zip_file; }
      return 0;
    }

    # Cleanup: Delete only the extracted files (not directories) and the orginal zip
    foreach my $file (@extracted_files) {
      if (-f $file) { unlink $file or &LogOut(0,"Zip File: Failed to delete $file: $!", $ErrorLog); } 
    } 
    if (-f $zip_file) { unlink $zip_file or &LogOut(0,"Zip File: Failed to delete $zip_file: $!", $ErrorLog); }     
	} else { 
		$err .=  qq|$file_type is an invalid file type for $userlogin\n|;
		&LogOut(0,"ValidateFileUpload: Invalid File Type: $file_type, $File, $File_Loc, $userlogin: $err, $client_ip",$ErrorLog);
		return 0;  
 	}  
}

sub Make_Zip_Game {
  # Set up an uploaded, validated zip game. Get the player count from the .chk file
  my ($id, $GameFile, @CHK) = @_;  # $id is the logged-in user, and thus the host creating the game
  my $sql; 
#   # run Make_CHK
#   my @CHK = &Read_CHK($GameFile); # There's no .chk file in an uploaded game, but Read_CHK will make one
#   # Determine # of players
#   unless (&Valid_CHK($GameFile)) {
#     &LogOut(0,"Make_Zip_Game: CHK File not valid", $ErrorLog);
#     $err .= "Valid_CHK generated an error for $GameFile. Please contact $mail_from.\n"; 
#     return;
#   } 
  my $num_players = (scalar @CHK) -3;  # There are 3 starting lines to a .chk file we need to remove
 
  # Get the game data for the game
  $sql = qq|SELECT * FROM Games WHERE GameFile = ?|;
  my $db = &DB_Open($dsn);
  if (my $sth = &DB_Call($db,$sql,$GameFile)) { 
    my $row = $sth->fetchrow_hashref(); 
    %GameValues = %{$row};  
    &LogOut(300,"Make_Zip_Game: Get Game data from $GameFile", $LogFile);
    $sth->finish();
  }
  # Add all the players (who are all the host) to the game 
  # Need to check to see if each player is an AI and not add them
  # The .chk file doesn't distinguish an AI player. 
  my $numAI = 0;
  for (my $i = 1; $i <= $num_players; $i++) {
    my $player_file = $Dir_Games . "/$GameFile/$GameFile" . '.m' . $i;
    unless ($i == 1 ) { # Player 1 can never be an AI
      ($aiEnabled, $aiRace, $aiSkill) = &Check_AI($player_file); # Results for RAce and Skill are strings
      &LogOut(300,"Make_Zip_Game: AI Results for $GameFile for $player_file: $aiEnabled, $aiRace, $aiSkill", $LogFile);
      #if ($aiEnabled) { next; }  # Don't insert AI players
      if ($aiEnabled && $aiRace ne $aiRace[7]) { next; }  # Don't insert AI players; Human(Inactive) (idAi 7) is a real player
    }
    $GameValues{'RaceFile'} = undef; # We don't have a race file for a zip game
    $GameValues{'RaceID'} = 0; # We don't have a race ID for a zip game  
    my $now = time();
    $sql = qq|INSERT INTO GameUsers (GameName, GameFile, RaceFile, RaceID, User_Login, DelaysLeft, PlayerID, PlayerStatus, JoinDate, LastSubmitted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);|;
    if (my $sth = &DB_Call($db,$sql,$GameValues{'GameName'}, $GameFile, $GameValues{'RaceFile'}, $GameValues{'RaceID'}, $GameValues{'HostName'}, $GameValues{'NumDelay'}, $i, 1, $now, 0)) { $sth->finish(); }
  } 
  # Pause the game so the host can update the players
  $sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ?;|;
  if (my $sth = &DB_Call($db,$sql,$GameFile)) {  $sth->finish(); }  
  
  # Email the site host that a game has been created
  $Subject = $mail_prefix . "Game Creation: $GameValues{'GameName'} ($GameFile)";
	$Message = "\n\nA zip game has been created: $GameValues{'GameName'} ($GameFile)\n";
	$smtp = &Mail_Open;
	&Mail_Send($smtp, $mail_from, $mail_from, $Subject, $Message); # notify site host
	&Mail_Close($smtp); 
  &DB_Close($db);
}

sub Move_Turn {
	use File::Copy;
	# Move the turn from the temp location to its final destination
	my ($Turn_File, $Turn_Name) = @_; 
 	my($Turn_Source)= $Dir_Upload . '/' . $Turn_File;  
 	my($Turn_Destination)= $Dir_Games . '/' . $Turn_Name . '/' . lc($Turn_File);  
	# If we got to here the file is valid, so we can overwrite
	move($Turn_Source, $Turn_Destination) or return 0;
	&LogOut(100,"Turn File $Turn_File moved from $Turn_Source > $Turn_Destination",$LogFile);
	return 1; 
}

sub Move_Race {
	use File::Copy;
	# Move the race from the temp location to its final destination
	my ($Race_Source, $Race_Destination) = @_; 
 	if (not(-f $Race_Destination)) { #if the file does not already exist
		if (move($Race_Source, $Race_Destination)) {
		  &LogOut(100,"Race File moved from $Race_Source to $Race_Destination",$LogFile);
		  return 1;
    } else { &LogOut(100,"Race File failed to move from $Race_Source to $Race_Destination, $client_ip",$ErrorLog); return 0;}
  } else {
		#otherwise tell them the file already exists
		&LogOut(0,"Move_Race: Race file $Race_Source already exists at $Race_Destination--nice try: $err, $client_ip",$ErrorLog);
		return 0;
  }
}

sub Save_File {
	my ($File) = @_; 
  # In Windows, Stars! turns are saved as upper case (esp. the file extension). In 
  #   Linux, the file extensions when created are lower case. So everything uploaded as 
  #   lower case appears to be the ideal simplest path. 
  #$File = lc($File);
  # Strip any path information off the uploaded File
  # Since for some reason some browsers (IE6) include it
  use File::Basename;
  if ($File) { 
    my $FileName = basename($File); 
    my $File_Loc = $Dir_Upload . '/' . $FileName;  #write out the race file to where it is supposed to go.
    &LogOut(100,"Writing out $FileName / $File to $File_Loc for $userlogin",$LogFile);
    unless (open (OUTFILE, '>', $File_Loc)) {
        &LogOut(0,"Error writing file $File_Loc for $userlogin, $client_ip", $ErrorLog);
        return;
    }   
    binmode(OUTFILE);
    while (read($File,$data,1024)) { print OUTFILE $data;   }
    close(OUTFILE); 
    #&LogOut(100,"chmod $mode, $File_Loc",$ErrorLog);
    umask 0002; 
    chmod 0660, $File_Loc;
    return $File_Loc;
  } 
}

sub Check_User {
  # Confirm the user submitting the file is actually in the game and the correct player
  my ($file_prefix, $user_login, $playerId) = @_;
  my %GameValues;
  my $sql = qq|SELECT * from GameUsers WHERE User_Login = ? AND GameFile = ? AND PlayerID = ?;|;
  my $db=&DB_Open($dsn);
#   if (my $sth = &DB_Call($db,$sql, $user_login, $file_prefix, $playerId)) { 
#     my $row = $sth->fetchrow_hashref(); %GameValues = %{$row};
#     $sth->finish();  
#   }
  if (my $sth = &DB_Call($db,$sql, $user_login, $file_prefix, $playerId)) { 
      if (my $row = $sth->fetchrow_hashref()) { %GameValues = %{$row}; }
      $sth->finish();  
  }
  &DB_Close($db);
  if ($GameValues{'User_Login'} eq $user_login) { 
    &LogOut(200,"Check_User: $file_prefix, $user_login, $playerId, $sql",$LogFile);
    return 1;
  } else {
    &LogOut(0,"Check_User: Attempt to upload turn for different player: $file_prefix, $user_login, $client_ip",$ErrorLog);
    return 0;
  }
}

sub Check_AI {
  # Determine if the .m file is an AI player.
  # mostly a duplicate of displayBlockRace and decryptBlockRace 
	my ($filename) = @_; 
  
  my @fileBytes = &readFile($filename);
  
  my ($aiEnabled, $aiRace, $aiSkill) = &decryptBlockRaceAI(@fileBytes);  #values for aiRace and $aiSkill are strings
  &LogOut(200,"Check_AI: Filename: $filename, Enabled: $aiEnabled, Race: $aiRace, Skill: $aiSkill",$LogFile);
  return $aiEnabled, $aiRace, $aiSkill;
}

sub decryptBlockRaceAI { # mostly a duplicate of displayBlockRace and decryptBlockRace
  my (@fileBytes) = @_;
  my @block;
  #my @data;
  my ($decryptedData, $encryptedBlock, $padding);
  my @decryptedData;
  my @encryptedBlock;
  my @outBytes;
  my ( $binSeed, $fShareware, $Player, $turn, $lidGame, $Magic, $fMulti, $dt);
  my ( $seedA, $seedB);
  my ( $FileValues, $typeId, $size );
  my $offset = 0; #Start at the beginning of the file
  my $playerId; 
  my ($aiEnabled, $aiRace, $aiSkill);
  my ($checkSum1, $checkSum2);
  while ($offset < @fileBytes) {
    # Get block info and data
    $FileValues = $fileBytes[$offset + 1] . $fileBytes[$offset];
    ( $typeId, $size ) = &parseBlock($FileValues, $offset);
    #@data =   @fileBytes[$offset+2 .. $offset+(2+$size)-1]; # The non-header portion of the block
    @block =  @fileBytes[$offset .. $offset+(2+$size)-1]; # The entire block in question
    my @data = @block[2..$#block];
    
    if ($typeId == 8) { # FileHeaderBlock, never encrypted
      # We always have this data before getting to block 6, because block 8 is first
      # If there are two (or more) block 8s, the seeds reset for each block 8
      ($binSeed, $fShareware, $Player, $turn, $lidGame, $Magic, $fMulti, $dt) = &getFileHeaderBlock(\@block);
      ($seedA, $seedB) = &initDecryption ($binSeed, $fShareware, $Player, $turn, $lidGame);
    } elsif ($typeId == 0) { # FileFooterBlock, not encrypted - skip
    } else {      # Everything else needs to be decrypted
      ($decryptedData, $seedA, $seedB, $padding) = &decryptBytes(\@data, $seedA, $seedB); 
      @decryptedData = @{ $decryptedData };
      # WHERE THE MAGIC HAPPENS
      if ($typeId == 6) { # Player Block
        $playerId = $decryptedData[0] & 0xFF; # Always 255 in a race file
          if ($playerId == $Player) { # Only check the file's own player
          # Byte 7 as 76543210
          #   Bit 0 is always 1, Bit 1 defines whether an AI is enabled :  0:off ,  1:on
          #   The 2s bit is 0 for Player, 1 for Human(inactive)
          #   bits 6,7,8 also flip changed to human(inactive)  but don't flip back
          $aiEnabled = ($decryptedData[7] >> 1) & 0x01;
          if ($aiEnabled) {
            # bits 23 defines how good the AI will be:
            $aiSkill = ($decryptedData[7] >> 2) & 0x07; #$aiSkill = ($decryptedData[7] >> 2) & 0x03;  #00 - Easy, 01 - Standard, 10 - Harder, 11 - Expert
            # Bit 4 is always 0
            # bits 765 define which PRT AI to use: 
            # 000 - HE - Robotoids, 001 - SS - Turindromes, 010 - IS - Automitrons
            # 011 - CA - Rototills, 100 - PP - Cybertrons, 101 - AR - Macinti, 111 - Human inactive / Expansion player
            # When human is set back to active from Inactive, bit 1 flips but bits 765 aren't reset to 0
            # So the values for Byte 7 for human are 1 (active) or 225 (active again) and 227 (inactive/expansion player)
            $aiRace =  ($decryptedData[7] >> 5) & 0x07;  
          } else { # There's no race or skill for a non-existent AI player
            $aiRace = '';
            $aiSkill = '';
          }
        } 
      }
      # END OF MAGIC
    } 
    $offset = $offset + (2 + $size); 
  } 
  #my @aiRaceName  = ('HE', 'SS', 'IS', 'CA', 'PP', 'AR', '', 'Human Inactive/Expansion');
  #my @aiSkillName = qw(Easy Standard Harder Expert);
  my $logRace  = $aiEnabled ? $aiRace[$aiRace]   : 'N/A';
  my $logSkill = $aiEnabled ? $aiSkill[$aiSkill] : 'N/A';
  &LogOut(200, "Check_AI decryptBlockRaceAI: Enabled: $aiEnabled, Race: $logRace ($aiRace), Skill: $logSkill ($aiSkill)", $LogFile);
  #return  $aiEnabled, $aiRace[$aiRace], $aiSkill[$aiSkill];
  return $aiEnabled, ($aiEnabled ? $aiRace[$aiRace] : ''), ($aiEnabled ? $aiSkill[$aiSkill] : '');
} # end sub