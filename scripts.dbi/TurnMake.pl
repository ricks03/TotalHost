#!/usr/bin/perl
# TurnMake.pl
# Master Turn Generation Program for TotalHost
# Rick Steeves th@corwyn.net
# 120808, 121016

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

use Net::SMTP;
use DBI;
do 'config.pl';   
use TotalHost; # eval'd at compile time
use StarStat;  # eval'd at compile time
use StarsBlock;# eval'd at compile time

# Usable from the command line for a single game. Just give it the gamefile.
my $commandline = $ARGV[0];

# The off switch in config.pl
if ($disableGenerate) {
  print "Turn generation is disabled (\$disableGenerate in config.pl).\n";
  &LogOut(100,"TurnMake: disabled by \$disableGenerate",$LogFile);
  exit 0;
}

# Get Time Information
($Second, $Minute, $Hour, $DayofMonth, $Month, $Year, $WeekDay, $WeekofMonth, $DayofYear, $IsDST, $CurrentDateSecs) = &GetTime; #So we have the time when we do the HTML
$SecOfDay = ($Minute * 60) + ($Hour * 60 * 60) + $Second;  # GetTime does not return this
$CurrentEpoch = time();

# my $environment = "TurnMake: Environment: PATH: $ENV{'PATH'}, DISPLAY: $ENV{'DISPLAY'}, PERL5LIB: $ENV{'PERL5LIB'}, WINEPREFIX: $ENV{'WINEPREFIX'}";
# print "$environment\n";
#&LogOut (400, $environment, $LogFile);

# Open the database
$db = &DB_Open($dsn);

# Only load the holiday information once, so we can reuse it.
#@Holiday = &LoadHolidays($db); #Load the dates for the holidays

# If a single game is specified, process only that game
if ($commandline) {
  # Execute for a single GameFile
  #$GameData = &LoadGamesInProgress($db,qq|SELECT * FROM Games WHERE (GameFile=\'$commandline\' AND (GameStatus=2 or GameStatus=3)) ORDER BY GameFile;|);
  unless (&valid_gamefile($commandline)) { print "Invalid GameFile $commandline\n"; &DB_Close($db); exit 0; }
  $GameData = &LoadGamesInProgress($db,qq|SELECT * FROM Games WHERE (GameFile=? AND (GameStatus=2 or GameStatus=3)) ORDER BY GameFile;|, $commandline);
} else {
  # Check all Games
  $GameData = &LoadGamesInProgress($db,qq|SELECT * FROM Games WHERE (GameStatus=2 or GameStatus=3) ORDER BY GameFile;|);
}
my @GameData = @$GameData;

# Check if the system has been powered off. If so, pause all games
if (-f $reboot_file) {
  my $PausedGames;
  my ($Message, $Subject);
  print "Turn Generation paused from power outage. Delete $reboot_file to resume operations.\n";
  $sql = qq|SELECT * from Games WHERE (Games.GameStatus = 2 OR Games.GameStatus = 3)|;
  if (my $sth = &DB_Call($db,$sql)) {
    while (my $row = $sth->fetchrow_hashref()) {
      ($User_ID, $User_Login, $User_First, $GameFile) =  ($row->{'User_ID'}, $row->{'User_Login'}, $row->{'User_First'}, $row->{'GameFile'});
      #&process_game_status($GameFile, 'Paused-Power Outage', ''); # No host name in TurnMake
      # Arguments are (GameFile, HostName, state, userlogin). No host name or login in TurnMake.
      &process_game_status($GameFile, '', 'Paused-Power Outage', '');
      $PausedGames .= "  $GameFile\n";  # List of games that will be paused.
		}
    $sth->finish();
  }
  # Notify admin that the internet is back up
  # Send email to admin that the system recently powered up
  $Subject = $mail_prefix . 'Power Restored';
	$Message = "\n\n$WWW_HomePage Power Restored.\n";
  $Message .= "Turn Generation paused from power outage. Delete $reboot_file to resume operations.";
  $Message .= "Active games set to Paused:\n$PausedGames";
  my $smtp = &Mail_Open;   
  &Mail_Send($smtp, $mail_from, $mail_from, $Subject, $Message); # notify site host
  &Mail_Close($smtp);
  # Log the events
  print "Mail sent to $mail_from about $reboot_file for $WWW_HomePage\n";
	&LogOut(0,"Power restored, $mail_from, $reboot_file, $WWW_HomePage",$LogFile);
  if (-f $reboot_file) { unlink $reboot_file; }  # Delete the power on file now that we clearly have power
  &DB_Close($db); 
  exit -1;   # Stop execution, since we have a changed game status state
} 
  
# Check to see if there's internet connectivity
$internet_status     = check_internet();  # 1 is up, 0 (or null) is down
$internet_down_count = get_internet_down_count();
if ($internet_status) {
  # If the internet is back up after being down, log the "up" time, clear the log, and set stored inactive events back to active
  internet_game_status('active');  # Set inactive events back to active
  clear_internet_log();
  # Check turn status and generate
} else {
    # Log the "down" status and increment the count
    my $log =  "Internet is down, $internet_down_count\n";
    print "$log\n";
    $internet_down_count++; # Just so we start at 1
    internet_log_status("$log");
    # If the down count reaches the threshold, set active events to inactive
    if ($internet_down_count >= $internet_threshold) {
        internet_game_status('inactive');
    }
    &DB_Close($db);  # Need to close since we're just exiting
    exit -2; # We have changed game state, so stop. 
}

# If we got here the power hasn't gone out and the Internet is up.
my $generated = &CheckandUpdate;
 
&DB_Close($db);

# Let us know whether any turn was generated
if ($generated) { exit 1;}  # Turn generated, Make_CHK run
else { exit 0;}   # Turn not generated

#####################################################################################

# Handy code reference for how variables work tho.
# sub Initialize { #Recreate all of the HTML pages for all of the games
# 	my $LoopPosition = 1;
# 	while ($LoopPosition <= $#GameData) { # For every game in progress
# 		print 'Initializing ' . $GameData[$LoopPosition]{'GameName'}. " Game\n";
# 		print "Values: Game Name: $GameData[$LoopPosition]{'GameName'}, Game File: $GameData[$LoopPosition]{'GameFile'}, Next Turn: $GameData[$LoopPosition]{'NextTurn'}, Status: $GameData[$LoopPosition]{'GameStatus'}\n";
# 		$LoopPosition++;
# 	}
# }

sub CheckandUpdate {
	my $LoopPosition = 0; #Start with the first game in the array.
  print "Starting to check games...  \n";
  #if ($#GameData <= 0) { print "\tNo games are currently active.\n"; }
  if (scalar(@GameData) == 0) { 
    print "\tNo games are currently active.\n"; 
    &LogOut(300, "CheckandUpdate: No games are currently active.", $LogFile); 
    return 0;  # As no work was done 
  }
  
  # This would be massively more clear if I read all of this in as a hash, instead
  # of an array. If I just moved $LoopPosition out, and instead performed this
  # as I walked thorugh the database. 
  # Heck, even if I read all the data in from the database, and then called this function one line/row
  # at a time. 
  #print "LOOP: $LoopPosition   Game Data: " . ($#GameData). "\n";
	while ($LoopPosition <= ($#GameData)) { # work the way through the array. Empty array = -1
		print "Checking whether to generate for Game $LoopPosition: $GameData[$LoopPosition]{'GameName'}: $GameData[$LoopPosition]{'GameFile'}..." . scalar localtime() . "\n";
		my($TurnReady) = 'False'; #Is it time to generate
		my($NewTurn) = 0; #Localize the value for Next Turn. The next turn won't change unless told to
    
    # Don't bother checking if the game is no longer active. 
#		if (($GameData[$LoopPosition]{'GameStatus'} != 9) && (&inactive_game($GameData[$LoopPosition]{'GameFile'}))) { # don't gen, and Pause the game
#	  } elsif ($GameData[$LoopPosition]{'GameStatus'} == 2 || $GameData[$LoopPosition]{'GameStatus'} == 3) { # if it's an active game 		
    if (&active_game($GameData[$LoopPosition]{'GameFile'})) { # Only if active, SQL filtered for game status 2 or 3.
    
      my $TurnsMissing = &Turns_Missing($GameData[$LoopPosition]{'GameFile'});
      my $AsAvailableGen = ($GameData[$LoopPosition]{'AsAvailable'} == 1 && !$TurnsMissing) ? 1 : 0;
	    #Game Type = 1 = Daily
			if ($GameData[$LoopPosition]{'GameType'} == 1 && ($CurrentEpoch > $GameData[$LoopPosition]{'NextTurn'} || ($GameData[$LoopPosition]{'AsAvailable'} == 1 && (!$TurnsMissing)))) { # GameType: turn set to daily
      	print "   $GameData[$LoopPosition]{'GameName'} : $GameData[$LoopPosition]{'GameFile'} is a daily game\n";
				$TurnReady = 'True';
				&LogOut(200,"\t$GameData[$LoopPosition]{'GameName'} : $GameData[$LoopPosition]{'GameFile'} is a daily game $CurrentEpoch  $GameData[$LoopPosition]{'NextTurn'}",$LogFile);	
				# Determine when the next turn would NORMALLY be from right now. 
				# Generate the next turn = midnight today +  days + hours (fixed)
				# Which makes the time stay constant
				($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$WeekDay);
				$NewTurn = $CurrentDateSecs + $DaysToAdd * 86400 + ($GameData[$LoopPosition]{'DailyTime'} *60*60); 			
			  # Advance to the next valid day if $NormalNextTurn isn't on a valid day
				while (&ValidTurnTime($NewTurn,'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { 
					# Get the weekday of the new turn so we can see if it's ok
					my ($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST) = localtime($NewTurn);
					# Move to the next available day
					($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$CWeekDay);
					$NewTurn = $NewTurn + ($DaysToAdd * 86400);
				}
				&LogOut(100,"Checkandupdate: New Turn : $NewTurn  TurnReady = $TurnReady",$LogFile);
				# If there are any delays set, then we need to clear them out, and reset the game status
				# since if we're generating with a turn missing we've clearly hit the window past the delays.
				#if ($GameData[$LoopPosition]{'DelayCount'} > 0) {
        if ($GameData[$LoopPosition]{'DelayCount'} > 0 && !$AsAvailableGen) {
					$sql = qq|UPDATE Games SET DelayCount = 0 WHERE GameFile = ?;|;
					if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(50, "Checkandupdate: Delay reset to 0 for $GameData[$LoopPosition]{'GameFile'}", $LogFile);
            $sth->finish(); 
          }
					$sql = qq|UPDATE Games SET GameStatus = 2 WHERE GameFile = ?;|;
					if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(50, "Checkandupdate: GameStatus reset to 2 for $GameData[$LoopPosition]{'GameFile'}", $LogFile); 
            $sth->finish(); 
          }
				}
      }
      
	    #Game Type = 2 = Hourly
			#elsif ($GameData[$LoopPosition]{'GameType'} == 2 && ($CurrentEpoch > $GameData[$LoopPosition]{'NextTurn'} || ($GameData[$LoopPosition]{'AsAvailable'} == 1 && (!$TurnsMissing)))) { # GameType: set time to generate hourly
      # A minute of grace: the next turn was set from the previous run's start time, and this run may start a second or two early
			elsif ($GameData[$LoopPosition]{'GameType'} == 2 && ($CurrentEpoch + 60 > $GameData[$LoopPosition]{'NextTurn'} || ($GameData[$LoopPosition]{'AsAvailable'} == 1 && (!$TurnsMissing)))) { # GameType: set time to generate hourly

				$TurnReady = 'True';
				print "   $GameData[$LoopPosition]{'GameName'} : $GameData[$LoopPosition]{'GameFile'} is an hourly game\n";
				# Generate the next turn now + number of hours (sliding)
        
				$NewTurn = $CurrentEpoch + ($GameData[$LoopPosition]{'HourlyTime'} *60 *60); 
        # Skip forward an hour at a time (or by the game interval if it is under an hour).
				# Stepping by a longer interval can miss every allowed time (e.g. 24 hours never changes the hour).
				my $SkipStep = ($GameData[$LoopPosition]{'HourlyTime'} < 1) ? $GameData[$LoopPosition]{'HourlyTime'} *60*60 : 3600;
				# Make sure we're generating on a valid day
				#while (&ValidTurnTime($NewTurn,'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + ($GameData[$LoopPosition]{'HourlyTime'} *60*60); }
				while (&ValidTurnTime($NewTurn,'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + $SkipStep; }
				# Make sure we're generating on a valid hour
				#while (&ValidTurnTime($NewTurn,'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + 3600; }
				while (&ValidTurnTime($NewTurn,'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + $SkipStep; }
				# and just to be sure, make sure today is ok to generate before we approve everything
				#if (&ValidTurnTime($CurrentEpoch, 'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) eq 'True') { $TurnReady = 'True'; } 
        #if (&ValidTurnTime($CurrentEpoch, 'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $TurnReady = 'False'; } 
        if (&ValidTurnTime($CurrentEpoch, 'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $TurnReady = 'False'; }
				&LogOut(100,"Checkandupdate: New Turn : $NewTurn  TurnReady = $TurnReady",$LogFile);
				# If there are any delays set, then we need to clear them out, and reset the game status
				# since if we're generating with a turn missing we've clearly hit the window past the delays.        
        if ($GameData[$LoopPosition]{'DelayCount'} > 0 && !$AsAvailableGen) {
					$sql = qq|UPDATE Games SET DelayCount = 0 WHERE GameFile = ?;|;
					if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(50, "Checkandupdate: Delay reset to 0 for $GameData[$LoopPosition]{'GameFile'}", $LogFile); 
            $sth->finish(); 
          }
					$sql = qq|UPDATE Games SET GameStatus = 2 WHERE GameFile = ?;|;
					if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(50, "Checkandupdate: GameStatus reset to 2 for $GameData[$LoopPosition]{'GameFile'}", $LogFile); 
            $sth->finish(); 
          }
				}
      }
	    #Game Type = 3 = As Required (Manual)
      elsif ($GameData[$LoopPosition]{'GameType'} == 3) {
        # TurnReady stays False unless AsAvailable fires below
        my $msg = "   $GameData[$LoopPosition]{'GameName'} : $GameData[$LoopPosition]{'GameFile'} is a manually generated game";
        if ($GameData[$LoopPosition]{'AsAvailable'}) { $msg .= " generating as available"; } 
        unless ($GameData[$LoopPosition]{'AsAvailable'} == 1 && !$TurnsMissing) {
          $msg .= ", skipping";
        }
        print "$msg.\n";
        &LogOut(200,"Checkandupdate: $msg",$LogFile);
      }
	    # As Available
      if ($GameData[$LoopPosition]{'AsAvailable'} == 1 && (!$TurnsMissing)) { # only check Generate As Available ongoing game status if necessary, if not, then return false
        $TurnReady = 'True';
        $AsAvailableGen = 1;
        &LogOut(50,"Checkandupdate: AsAvailable - all turns in for $GameData[$LoopPosition]{'GameFile'}, generating",$LogFile);
     }

    # OnlyIfAvailable: prevent generation if turns are not all in, regardless of GameType
    if ($GameData[$LoopPosition]{'OnlyIfAvailable'} == 1 && $TurnsMissing) {
      $TurnReady = 'False';
      &LogOut(50,"Checkandupdate: OnlyIfAvailable - turns missing for $GameData[$LoopPosition]{'GameFile'}, skipping",$LogFile);
    }
          
			# Calculate when the next turn is due incremented by the correct amount
      # Game Type = 1 = Daily
			if ($GameData[$LoopPosition]{'GameType'} == 1) { #New Turn time = This turn time for today + X days
				&LogOut(200,"  $GameData[$LoopPosition]{'GameName'} is a daily game $CurrentEpoch  $GameData[$LoopPosition]{'NextTurn'}",$LogFile);	
				# Determine when the next turn would NORMALLY be from right now. 
				# Generate the next turn = midnight today +  days + hours (fixed)
				# Which makes the time stay constant
				($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$WeekDay,$GameData[$LoopPosition]{'DailyTime'},$SecOfDay);
				#my $NormalNextTurn = $CurrentDateSecs + ($DaysToAdd * 86400) + ($GameData[$LoopPosition]{'DailyTime'} *60*60); 	
        my $NormalNextTurn = &DailyTurnTime($CurrentEpoch, $DaysToAdd, $GameData[$LoopPosition]{'DailyTime'});		
				($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$NextDayOfWeek);
				#$NormalNextTurn = $NormalNextTurn + ($DaysToAdd * 86400);
        $NormalNextTurn = &DailyTurnTime($NormalNextTurn, $DaysToAdd, $GameData[$LoopPosition]{'DailyTime'});
				# Advance to the next valid day if $NormalNextTurn isn't on a valid day
				while (&ValidTurnTime($NormalNextTurn,'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { 
					my ($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST, $CSecOfDay) = &CheckTime($NormalNextTurn);
					($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$CWeekDay); 
					#$NormalNextTurn = $NormalNextTurn + ($DaysToAdd * 86400); 
          $NormalNextTurn = &DailyTurnTime($NormalNextTurn, $DaysToAdd, $GameData[$LoopPosition]{'DailyTime'});
				}

				# Determine when the next turn would be based on NextTurn
				# This is generating from NextTurn, so should only increment in days, not Days + hours like you
				# do when calculating from SecOfDay
				($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST, $CSecOfDay) = &CheckTime($GameData[$LoopPosition]{'NextTurn'});
				($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$CWeekDay,$GameData[$LoopPosition]{'DailyTime'},$CSecOfDay);
				#$NewTurn = $GameData[$LoopPosition]{'NextTurn'} + ($DaysToAdd * 86400); 
        $NewTurn = &DailyTurnTime($GameData[$LoopPosition]{'NextTurn'}, $DaysToAdd, $GameData[$LoopPosition]{'DailyTime'});
				print "  1: New Turn = " . localtime($NewTurn) . " DaysToAdd = $DaysToAdd\n";
				# Advance to the next valid day if $NewTurn isn't on a valid day
				while (&ValidTurnTime($NewTurn,'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { 
					my ($CSecond, $CMinute, $CHour, $CDayofMonth, $CMonth, $CYear, $CWeekDay, $CDayofYear, $CIsDST, $CSecOfDay) = &CheckTime($NewTurn);
					($DaysToAdd, $NextDayOfWeek) = &DaysToAdd($GameData[$LoopPosition]{'DayFreq'},$CWeekDay); 
					#$NewTurn = $NewTurn + ($DaysToAdd * 86400); 
          $NewTurn = &DailyTurnTime($NewTurn, $DaysToAdd, $GameData[$LoopPosition]{'DailyTime'});
				}
				print "  2: New Turn Adjusted = " . localtime($NewTurn) . "\n";

        # Right here we have three date variables: $NewTurn, $NormalNextTurn, $GameData[$LoopPosition]{'NextTurn'}
        # $NewTurn - next turn based on  $GameData[$LoopPosition]{'NextTurn'}
        # $NormalNextTurn - next turn based on "now"
        # $GameData[$LoopPosition]{'NextTurn'} - Next turn from last time
        #
        # If the game is delayed, pick the larger of $NormalNextTurn and $GameData[$LoopPosition]{'NextTurn'}
        # Otherwise pick the larger of $NormalNextTurn and $NewTurn
        # If the turn based on NextTurn is more than the normal next turn date, 
        # and the game is delayed, don't decrease when the turn is due
        # Now we need to "protect" next turn in case a delayed game is even farther out  
        # but only for games that are (still) delayed
        if ($GameData[$LoopPosition]{'DelayCount'} > 1 && $GameData[$LoopPosition]{'GameStatus'} == 3)	{
          if ( $GameData[$LoopPosition]{'NextTurn'} > $NormalNextTurn ) { 
            $NewTurn = $GameData[$LoopPosition]{'NextTurn'}; 	
            &LogOut(200,"checkandupdate: NewTurn: $GameData[$LoopPosition]{'NextTurn'} > DB: $NormalNextTurn . Protecting.",$LogFile); 
          } else { 
            $NewTurn = $NormalNextTurn; 
          } 
        } else { 
          # For a game that isn't currently delayed
					if ($NewTurn > $NormalNextTurn) {  
						&LogOut(200,"checkandupdate: NewTurn: $NewTurn > NormalNextTurn: $NormalNextTurn",$LogFile); 
						# Don't increase the turn if it's already far enough in the future. 
						$NewTurn = $NormalNextTurn;
						print '  3: New Turn True = ' . localtime($NewTurn) . "\n";
					}
        }
				print '  4: New Turn Final = ' . localtime($NewTurn) . "\n";
			}
        
      # Game Type = 2 = Hourly
			# Next turn is generated Now + Game Interval
			elsif ($GameData[$LoopPosition]{'GameType'} == 2) { #
				# Determine when the next turn would normally be. 
        # Skip forward an hour at a time (or by the game interval if it is under an hour).
				my $SkipStep = ($GameData[$LoopPosition]{'HourlyTime'} < 1) ? $GameData[$LoopPosition]{'HourlyTime'} *60*60 : 3600;
				my $NormalNextTurn = $CurrentEpoch + (($GameData[$LoopPosition]{'HourlyTime'} *60 *60) * 2); 
				#while (&ValidTurnTime($NormalNextTurn, 'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NormalNextTurn = $NormalNextTurn + ($GameData[$LoopPosition]{'HourlyTime'}*60*60); }
				#while (&ValidTurnTime($NormalNextTurn,'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NormalNextTurn = $NormalNextTurn + 3600; }
				while (&ValidTurnTime($NormalNextTurn, 'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NormalNextTurn = $NormalNextTurn + $SkipStep; }
				while (&ValidTurnTime($NormalNextTurn,'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NormalNextTurn = $NormalNextTurn + $SkipStep; }
				$NewTurn = $CurrentEpoch + ($GameData[$LoopPosition]{'HourlyTime'}*60*60); 
				#while (&ValidTurnTime($NewTurn, 'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + ($GameData[$LoopPosition]{'HourlyTime'}*60*60); }
				#while (&ValidTurnTime($NewTurn,'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + 3600; }
				while (&ValidTurnTime($NewTurn, 'Day',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + $SkipStep; }
				while (&ValidTurnTime($NewTurn,'Hour',$GameData[$LoopPosition]{'DayFreq'}, $GameData[$LoopPosition]{'HourFreq'}) ne 'True') { $NewTurn = $NewTurn + $SkipStep; }
				#if ($NewTurn > $NormalNextTurn) {  
        if ($NewTurn > $NormalNextTurn && $GameData[$LoopPosition]{'NextTurn'} >= $CurrentEpoch) {
					&LogOut(200,"checkandupdate: $NewTurn > $NormalNextTurn, ; keeping existing (future) NextTurn",$LogFile); 
					# Don't increase the turn if it's already far enough in the future. 
					$NewTurn = $GameData[$LoopPosition]{'NextTurn'};
	      }
        # Now we need to "protect" next turn in case a delayed game is even farther out
        # but only for games that are (still) delayed
        if ($GameData[$LoopPosition]{'DelayCount'} > 1 && $GameData[$LoopPosition]{'GameStatus'} == 3)	{
          if ( $GameData[$LoopPosition]{'NextTurn'} > $NewTurn) { 
            $NewTurn = $GameData[$LoopPosition]{'NextTurn'}; 	
            &LogOut(200,"checkandupdate: $NewTurn > $GameData[$LoopPosition]{'NextTurn'}. Protecting.",$LogFile); 
          }
        }
      }	
      
	    # If a turn is ready, generate it and process it through. 
			if ($TurnReady eq 'True') {
				#&UpdateNextTurn($db, $NewTurn, $GameData[$LoopPosition]{'GameFile'}, $GameData[$LoopPosition]{'LastTurn'});
        # Don't update the next turn if the game is delayed. 
        &UpdateNextTurn($db, $NewTurn, $GameData[$LoopPosition]{'GameFile'}, $GameData[$LoopPosition]{'LastTurn'}) unless ($AsAvailableGen && $GameData[$LoopPosition]{'DelayCount'} > 0);				
        &UpdateLastTurn($db,time(), $GameData[$LoopPosition]{'GameFile'});		
				&LogOut(100,"Turn READY for $GameData[$LoopPosition]{'GameFile'}",$LogFile);
				my $HSTFile = $Dir_Games . '/' . $GameData[$LoopPosition]{'GameFile'} . '/' . $GameData[$LoopPosition]{'GameFile'} . '.hst';
				# Get the current turn and don't force generate on the first two turns, regardless. 
				($Magic, $lidGame, $ver, $HST_Turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($HSTFile);
				# Check to see if it's a force gen game, and if so increase the number of times the game will generate unless first two turns
				my($NumberofTurns) = 1;
				if ($GameData[$LoopPosition]{'ForceGen'} == 1 && $HST_Turn != 2400 && $HST_Turn != 2401) {
					$NumberofTurns = $GameData[$LoopPosition]{'ForceGenTurns'};
					my $NumberofTimes = $GameData[$LoopPosition]{'ForceGenTimes'} -1;
					# Update NumberofTimes
					$sql = qq|UPDATE Games SET ForceGenTimes = $NumberofTimes WHERE GameFile = ?|;
					if (my $sth = &DB_Call($db,$sql, $GameData[$LoopPosition]{'GameFile'})) {
            &LogOut(200,"Decremented ForceGenTimes for $GameData[$LoopPosition]{'GameFile'}",$LogFile);
            $sth->finish(); 
          }
					else { &LogOut(200,"Failed to Decrement ForceGenTimes for $GameData[$LoopPosition]{'GameFile'}",$ErrorLog);}
					if ($NumberofTimes <= 0) { #If the game is no longer forced, unforce game
						$sql = qq|UPDATE Games SET ForceGen = 0 WHERE GameFile = ?;|;
						if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
              &LogOut(200,"Forcegen set to 0 for $GameData[$LoopPosition]{'GameFile'}",$LogFile);
              $sth->finish(); 
            }
						else { &LogOut(0,"Failed to set forcegen to 0 for $GameData[$LoopPosition]{'GameFile'}",$ErrorLog); }
					}
				}        
        print "\tGenerating turn for $GameData[$LoopPosition]{'GameFile'}\n"; # If running from the CLI, output that a turn is being generated
        #&GenerateTurn($NumberofTurns, $GameData[$LoopPosition]{'GameFile'}); 
        unless (&GenerateTurn($NumberofTurns, $GameData[$LoopPosition]{'GameFile'})) {
          # Stars! did not produce a new year. Put the times back so the next run tries again,
          # pause the game so it does not fail every few minutes, and tell the admin. No player email.
          &UpdateNextTurn($db, $GameData[$LoopPosition]{'NextTurn'}, $GameData[$LoopPosition]{'GameFile'}, $GameData[$LoopPosition]{'LastTurn'});
          &UpdateLastTurn($db, $GameData[$LoopPosition]{'LastTurn'}, $GameData[$LoopPosition]{'GameFile'});
          if (my $sth = &DB_Call($db, qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ?;|, $GameData[$LoopPosition]{'GameFile'})) { $sth->finish(); }
          my $smtp = &Mail_Open;
          &Mail_Send($smtp, $mail_from, $mail_from, $mail_prefix . "Turn generation FAILED for $GameData[$LoopPosition]{'GameFile'}", "Stars! did not generate a new year for $GameData[$LoopPosition]{'GameName'} ($GameData[$LoopPosition]{'GameFile'}). The game has been paused. Check the error log.");
          &Mail_Close($smtp);
          print "\tERROR: turn did not generate for $GameData[$LoopPosition]{'GameFile'}\n";
          $LoopPosition++; next;
        }
        sleep 2; # Give a moment if a turn is generated.
        
        #if ($mergeFiles && $GameData[$LoopPosition]{'Teams'}) { &MergeFiles($GameData[$LoopPosition]{'GameFile'}); }
        
        # Decrement the delay if we ended up generating due to As Available.
        if ($GameData[$LoopPosition]{'AsAvailable'} == 1 && $GameData[$LoopPosition]{'DelayCount'} > 0) {
          $sql = qq|UPDATE Games SET DelayCount = DelayCount -1 WHERE GameFile = ?;|;
          if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(50, "Checkandupdate: AsAvailable decremented delay for $GameData[$LoopPosition]{'GameFile'}", $LogFile); 
            $sth->finish(); 
          }
          if ($GameData[$LoopPosition]{'DelayCount'} == 1) { # which is now really 0
            $sql = qq|UPDATE Games SET GameStatus = 2 WHERE GameFile = ?;|;
            if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(50, "Checkandupdate: GameStatus reset to 2 for $GameData[$LoopPosition]{'GameFile'}", $LogFile);
            $sth->finish();  
            }
          }
        }        
        
#         &updateList($GameData[$LoopPosition]{'GameFile'}, 1); # update List files for exploit detection
        &updateList($GameData[$LoopPosition]{'GameFile'}, $GameData[$LoopPosition]{'Exploit'}); # update List files for exploit detection if selected
        &cleanFiles($GameData[$LoopPosition]{'GameFile'}, $GameData[$LoopPosition]{'Sanitize'}); # Clean the .m files of player information if selected
        if ($mergeFiles && $GameData[$LoopPosition]{'Teams'}) { &MergeFiles($GameData[$LoopPosition]{'GameFile'}); }
        if ($GameData[$LoopPosition]{'PublicMessages'}) { &publicMessages($GameData[$LoopPosition]{'GameFile'})}; # create public .messages file
        &Make_CHK($GameData[$LoopPosition]{'GameFile'}); # Update the .chk file so it's current for the new turn, $TurnReady=True

				# get updated current turn so you can put it in the email, can vary based on force gen.
				($Magic, $lidGame, $ver, $HST_Turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($HSTFile);
				$GameData[$LoopPosition]{'NextTurn'} = $NewTurn; 

				my @CHK = &Read_CHK($GameData[$LoopPosition]{'GameFile'});
        
				# If Game was flagged as Delayed, once we generate it's not anymore
				if ($GameData[$LoopPosition]{'GameStatus'} == 3 && $GameData[$LoopPosition]{'DelayCount'} <= 1) { #  in-memory value is one behind the DB value after the decrement
					$sql = qq|UPDATE Games SET GameStatus = 2 WHERE GameFile = ?;|;
					if (my $sth = &DB_Call($db,$sql,$GameData[$LoopPosition]{'GameFile'})) { 
            &LogOut(100, "TurnMake: Resetting Game Status for $GameData[$LoopPosition]{'GameFile'} to Active", $LogFile);
            $sth->finish(); 
          } else { &LogOut(0, "TurnMake: Failed to Reset Game Status for $GameData[$LoopPosition]{'GameFile'} to Active", $ErrorLog); }
				}
        
        # Decide whether to set player to Inactive
        # Read in the game and player information from the .chk File
    		my($InactivePosition) = 3;
        my $InactiveMessage = '';
        while ($CHK[$InactivePosition]) {  #read .chk file lines
    			my ($CHK_Status, $CHK_Player) = &Eval_CHKLine($CHK[$InactivePosition]);
    			my($Player) = $InactivePosition -2;  # Since the first two lines are other information
     			my $MFile = $Dir_Games . '/' . $GameData[$LoopPosition]{'GameFile'} . '/' . $GameData[$LoopPosition]{'GameFile'} . '.m' . $Player;
          &LogOut(300, "TurnMake: .m File: $MFile", $LogFile);
          # Get the Turn Year information for the player
    			($Magic, $lidGame, $ver, $turn, $iPlayer, $dt, $fDone, $fInUse, $fMulti, $fGameOver, $fShareware) = &starstat($MFile);
    			$TurnYears = $HST_Turn - $turn + 1; 
          &LogOut(299, "TurnMake: Player: $Player Status: $CHK_Status  TurnYears: $TurnYears Player: $CHK_Player", $LogFile);
    			# Get the Player Status values for the current player
          $GameFile = $GameData[$LoopPosition]{'GameFile'};
          # Get the player informaton for this player on this row
    			$sql = qq|SELECT Games.GameFile, GameUsers.User_Login, GameUsers.PlayerID, GameUsers.PlayerStatus, _PlayerStatus.PlayerStatus_txt FROM _PlayerStatus INNER JOIN (User INNER JOIN (Games INNER JOIN GameUsers ON (Games.GameFile = GameUsers.GameFile) AND (Games.GameFile = GameUsers.GameFile)) ON User.User_Login = GameUsers.User_Login) ON _PlayerStatus.PlayerStatus = GameUsers.PlayerStatus WHERE (((Games.GameFile)=?) AND ((GameUsers.PlayerID)=?));|;
    			if (my $sth = &DB_Call($db,$sql,$GameFile,$Player)) { 
            my $row = $sth->fetchrow_hashref(); 
            %PlayerValues = %{$row}; 
            $sth->finish();
          } 
    			# If the player is active, AND the number of turns missed is greater than AutoInactive, set the player to Idle
          &LogOut(300, "TurnMake: Player: $Player, Player Status: $PlayerValues{'PlayerStatus'}, AutoInactive: $GameData[$LoopPosition]{'AutoInactive'}, TurnYears: $TurnYears ", $LogFile); 
    			#if (($PlayerValues{'PlayerStatus'} == 1) && ($GameData[$LoopPosition]{'AutoInactive'}) && ($TurnYears >= $GameData[$LoopPosition]{'AutoInactive'})) {
          if (($PlayerValues{'PlayerStatus'} == 1) && ($GameData[$LoopPosition]{'AutoInactive'}) && (($TurnYears - 1) >= $GameData[$LoopPosition]{'AutoInactive'})) {
            &LogOut(300, "TurnMake: Need to set Player $Player to Idle", $LogFile);  
            $sql = qq|UPDATE GameUsers SET PlayerStatus=4 WHERE PlayerID = ? AND GameFile = ?;|;
          	if (my $sth = &DB_Call($db,$sql,$Player,$GameFile)) { 
              &LogOut(100,"TurnMake: Player $Player Status updated to Idle for $GameFile having missed " . ($TurnYears - 1) . " turns", $LogFile); 
              # Create the message for the email
              $InactiveMessage .= "Player $Player Status changed to Idle. No turns submitted for " . ($TurnYears - 1) . " turn(s).\n";
              $sth->finish(); 
            } else { &LogOut(0, "TurnMake: Player $Player Status failed to update to Idle for $GameFile", $ErrorLog); }
          } else { }  # no need to do anything otherwise 
   			  undef %PlayerValues; # Need to clear array to be ready for the next player
    			$InactivePosition++;
    		}
       
				# Get the array into a format I can pass to the subroutine, which involves converting it to a direct hash.
				# If you're confused about why you use an '@' there on a hash slice instead of a '%', think of it like this. 
				# The type of bracket (square or curly) governs whether it's an array or a hash being looked at. 
				# On the other hand, the leading symbol ('$' or '@') on the array or hash indicates whether you are getting back 
				# a singular value (a scalar) or a plural one (a list).
				my $GameValues = $GameData[$LoopPosition];
				%GameValues = %$GameValues;
				$GameValues{'Message'} = "New turn available at $WWW_HomePage\n";
        # If any player(s) were set idle, add that to the email notification
        $GameValues{'Message'} .= $InactiveMessage; 
				$GameValues{'HST_Turn'} = $HST_Turn;
				# Adjust the display value of next turn in case there's DST
				# Since we've updated last turn, we need to use the original
				#$GameValues{'NextTurn'} = &FixNextTurnDST($GameValues{'NextTurn'}, $GameData[$LoopPosition]{'LastTurn'},1);        
				&Email_Turns($GameData[$LoopPosition]{'GameFile'}, \%GameValues, 1); 
			}
			#Print when the next turn will be generated.
			if ($NewTurn) { print "\t1:Next turn for $GameData[$LoopPosition]{'GameFile'} gen on/after $NewTurn: " . localtime($NewTurn); }
			else { print "\t2:Next turn for $GameData[$LoopPosition]{'GameFile'} gen on/after $GameData[$LoopPosition]{'NextTurn'}: " . localtime($GameData[$LoopPosition]{'NextTurn'}); }
			if ($GameData[$LoopPosition]{'AsAvailable'} == 1) {	print ' or when all turns are in'; }		
			print "\n";
    } elsif ($GameData[$LoopPosition]{'GameStatus'} == 4) { print "\tGame $GameData[$LoopPosition]{'GameFile'} Paused\n"; } 
    $LoopPosition++;	#Now increment to check the next game
  }   
}

# Pause a game that a turn hasn't been taken in too long based on $max_inactivity
sub active_game {
	my ($GameFile) = @_;
  my @UserData;
	# Determine when the last game turn was submitted
	my $UserCounter = 0;
	my %UserValues;
	my $LastSubmitted = -1;

	my $db = &DB_Open($dsn);
	# Read in all the user data for the game.
	my $sql = qq|SELECT * FROM GameUsers WHERE GameFile = ?;|;
	if (my $sth = &DB_Call($db,$sql, $GameFile)) { 	
    while (my $row = $sth->fetchrow_hashref()) { 
      my %UserValues = %{$row};
  		$UserCounter++;
  		$UserData[$UserCounter] = { %UserValues };
  		# Get the largest/ most recent Last Generated value
  		if ($UserData[$UserCounter]{'LastSubmitted'} > $LastSubmitted ) { $LastSubmitted = $UserData[$UserCounter]{'LastSubmitted'}; }
  	} 
    $sth->finish(); 
  }
	#while ( my ($key, $value) = each(%UserValues) ) { print "$key => $value\n"; }

	my $currenttime = time();
	# Check to see if it's been too long since a turn was generated
	# Can't use .x[n] file date because it gets removed when turns gen.
	if ((($currenttime - $LastSubmitted) > ($max_inactivity * 86400)) && ($LastSubmitted > 0)) {
		my $log = "\t$GameFile paused. Inactive more than $max_inactivity days, last submitted on " . localtime($LastSubmitted); 
		&LogOut(50,$log, $ErrorLog);
# End/Pause the game
# 		$sql = qq|UPDATE Games SET GameStatus = 4 WHERE GameFile = ?;|;
# 		if (my $sth = &DB_Call($db,$sql,$GameFile)) {
# 			&LogOut(100, "active_game: $GameFile Ended/Paused. $log", $ErrorLog);
#       print "$log\n";
#       $sth->finish(); 
# 		} else {
# 			&LogOut(0, "active_game: $GameFile Failed to end $log, $sql", $ErrorLog);
# 		}
		# Pause the game and email the host and players
		if (&process_game_status($GameFile, '', 'Paused-Inactive', '')) {
			&LogOut(100, "active_game: $GameFile Paused. $log", $ErrorLog);
      print "$log\n";
		} else {
			&LogOut(0, "active_game: $GameFile Failed to pause. $log", $ErrorLog);
		}
		&DB_Close($db); 
    return 0; 
	} else { &DB_Close($db); return 1; }
}

# Detection of Internet outages. Handle setting Games to inactive (when down) and notifying (when up)
sub internet_game_status {
  my ($status) = @_;
  if ($status eq 'inactive') {
    # Fetch all active games and set them to inactive
    if ( $internet_down_count >= $internet_threshold ) {
      print "Updating Active (Game Status = 2|3) to Paused : Internet down count $internet_down_count >=  Internet Threshold $internet_threshold\n";
      &LogOut(0,"Internet outage detected ($internet_down_count), $mail_from, $WWW_HomePage",$ErrorLog);
      $sql = qq|SELECT Games.GameFile, Games.GameStatus, Games.HostName from Games WHERE (Games.GameStatus = 2 OR Games.GameStatus=3)|;
      if (my $sth = &DB_Call($db,$sql)) {
        while (my $row = $sth->fetchrow_hashref()) {
          ($GameFile, $GameStatus, $HostName) = ($row->{'GameFile'}, $row->{'GameStatus'}, $row->{'HostName'});
          #&process_game_status($GameFile, 'Paused-Internet Outage', '', ''); # No host name in TurnMake
          # Arguments are (GameFile, HostName, state, userlogin). No host name or login in TurnMake.
          &process_game_status($GameFile, '', 'Paused-Internet Outage', '');
        }
        $sth->finish(); 
      }
    } else {
      print "Internet down count is $internet_down_count, waiting for $internet_threshold\n";
    }
  } elsif ($status eq 'active') {
    # Only do something if the internet was just down
    if (-s $internet_status_log) {  # If the file is present, and not empty
      # Notify admin that the internet is back up
      print "Internet restored, emailing $mail_from.\n";
      $Subject = $mail_prefix . 'Internet Restored';
    	$Message = "\n\n$WWW_HomePage Internet Restored.\n";
    	$Message .= "All active games were paused when the outage was detected.\n";
      $Message .= "Total Internet Down count: $internet_down_count\n";
      my $smtp = &Mail_Open;   
	    &Mail_Send($smtp, $mail_from, $mail_from, $Subject, $Message); # notify site host
	    &Mail_Close($smtp);
      # Log the events
    	&LogOut(0,"Internet restored, $mail_from, $WWW_HomePage",$LogFile);
    }
  }
}