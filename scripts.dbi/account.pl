#!/usr/bin/perl
# account.pl
# Account management for TotalHost
# Formerly a RallyPt File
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

use CGI qw(:standard);
use CGI::Session qw/-ip-match/;
CGI::Session->name('TotalHost');
use Digest::SHA1  qw(sha1 sha1_hex sha1_base64);
use Email::Valid;
use DBI;
do 'config.pl';
use TotalHost;

my %in; 

# The _new_ way (from like 10 years ago)
#foreach my $field (param()) { $in{$field} = param($field); }
foreach my $field (param()) {
   my $value = param($field);  # Get the values for the current parameter in list context
   $in{$field} = clean($value);  # Clean and assign to %in hash
}

#my $cgi = CGI->new;   
#my $cookie = $cgi->cookie('TotalHost');
#my $session = CGI::Session->new("driver:File", $cgi, {Directory=>"$Dir_Sessions"});
# Doesn't need to validate, because everything in here doesn't require auth.
#&validate($cgi,$session);
#$id = $session->param("userid");

#print $cgi->header();

if ($in{'action'} eq 'login') { &login; exit;
} elsif ($in{'action'} eq 'logout' || $in{'action'} eq 'logoutfull') { 
	my $cgi = CGI->new;
	my $cookie = &get_cookie($cgi);
	my $session = CGI::Session->load("driver:File", $cookie, {Directory=>"$Dir_Sessions"});
	$cookie = $session->id unless $cookie;
	if ($in{'action'} eq 'logout') { &logout($cgi,$session); exit;}
	elsif ($in{'action'} eq 'logoutfull') { &logoutfull($cgi,$session); exit;
	} else { &LogOut(10,"ERROR: How did we get here 1",$ErrorLog);
	}
}

my $cgi = CGI->new;   
my $cookie = $cgi->cookie('TotalHost');
my $session = CGI::Session->load("driver:File", $cookie, {Directory=>"$Dir_Sessions"});
print $cgi->header();

&html_top($cgi, $session, $note);

if ($in{'action'} eq 'add_user' || $in{'action'} eq 'activate_user' ) {
	%menu_left = 	(
				"1About Us"			=> "$WWW_Scripts/index.pl?lp=home&cp=aboutus",
				"2FAQ"				=> "$WWW_Scripts/index.pl?lp=home&cp=faq",
				"3Strategy Guide"	=> "/Strategy/ssg.htm",
				"4Downloads"		=> "$WWW_Scripts/index.pl?lp=home&cp=downloads",
				"3Order of Events"	=> "$WWW_Scripts/index.pl?lp=home&cp=orderofevents",
				"3Game Defaults"	=> "$WWW_Scripts/index.pl?lp=home&cp=gamedefaults",
				"5Other Sites"	=> "$WWW_Scripts/index.pl?lp=home&cp=othersites",
				"3Game Policies"	=> "$WWW_Scripts/index.pl?lp=home&cp=policies",
 				"9Log In" 			=> "$WWW_Scripts/index.pl?cp=login_page",
 				"9Sign Up" 			=> "$WWW_Scripts/index.pl?cp=create"
				);
} else {
# %menu_left = 	(
#  				"1Log In" 			=> "$WWW_Scripts/index.pl?cp=login_page",
#  				"2Sign Up" 			=> "$WWW_Scripts/index.pl?cp=create",
#  				"3Reset Password" 	=> "$WWW_Scripts/index.pl?cp=reset_user",
#  				"4Logout" 			=> "$WWW_Scripts/index.pl?cp=logout",
#  				);
# # 				"5Erase" 			=> "$WWW_Scripts/index.pl?cp=logoutfull"
%menu_left = 	(
 				"1Log In" 			=> "$WWW_Scripts/index.pl?cp=login_page",
 				"2Sign Up" 			=> "$WWW_Scripts/index.pl?cp=create",
 				"4Logout" 			=> "$WWW_Scripts/index.pl?cp=logout",
 				);
# 				"5Erase" 			=> "$WWW_Scripts/index.pl?cp=logoutfull"
}

&html_left(\%menu_left);

# cp
print '<td>';
if ($in{'action'} eq 'add_user') { &add_user; 
#} elsif ($in{'action'} eq 'create_user') { &create_user; 
} elsif ($in{'action'} eq 'activate_user') { &activate_user; 
} elsif ($in{'action'} eq 'reset_user') { &reset_user; 
} elsif ($in{'action'} eq 'reset_password') { &reset_password; 
} elsif ($in{'action'} eq 'reset_password2') { &reset_password2; 
#} elsif ($in{'action'} eq 'change_password') { &change_password($session); 
} elsif ($in{'action'} eq 'login_fail') { 
    print "<P>Login failed! (The User Name is case-sensitive, and the account must be activated.)"; 
    print qq|<P>Do you need to <a href=/scripts/index.pl?cp=reset_user>Reset your password</a>?|;
} elsif ($in{'action'} eq '') { print "No action specified\n"; 
} else { print "error with action: " . &html_escape($in{'action'}) . "\n"; }
print '</td>';

# RP
print qq|<td width="$rp_width"></td>\n|;

########################################

sub add_user {
	my $User_First = $in{'User_First'};
	my $User_Last = $in{'User_Last'};
	my $User_Login = $in{'User_Login'};
	my $User_Email = $in{'User_Email'};
  my $valid_email = Email::Valid->address($User_Email);
	my $pass_len = ($in{'pass_len'} =~ /^\d+$/) ? $in{'pass_len'} : 0;
  # Letters, numbers, dot, dash and underscore only. The column is varchar(25).
  my $valid_login = ($User_Login =~ /^[A-Za-z0-9._-]{3,25}$/) ? 1 : 0;

	my $User_Password = $in{'User_Password'};
  
  # Check to see that fields were filled out
  #if ($User_First && $User_Last && $User_Login && $User_Email && $valid_email && ($pass_len >= $min_password_length)) {
  if ($User_First && $User_Last && $User_Login && $valid_login && $User_Email && $valid_email && ($pass_len >= $min_password_length)) {  
  	my $db = &DB_Open($dsn);
    # The user limit has to be checked here too. Checking only when the form is shown is easy to step around.
    my $User_Count = 0;
    if (my $sth = &DB_Call($db, qq|SELECT Count(User_ID) FROM User;|)) {
      ($User_Count) = $sth->fetchrow_array();
      $sth->finish();
    }
    if ($User_Count >= $max_users) {
      print "<P>The site has reached its maximum of $max_users users. Please contact $mail_from.\n";
      &LogOut(100,"Account creation refused, at max_users $max_users",$LogFile);
      &DB_Close($db);
      return;
    }
    
  	my $Date =&GetTimeString();
  	my $hash = $in{'User_Password'} . $secret_key;
  	my $passhash = sha1_hex($hash); 
  	#my $sql = qq|INSERT INTO User (`User_Login`, `User_Last`, `User_First`, `User_Password`, `User_Email`, `User_Timezone`, `User_Status`, `User_Creation`, `User_Modified`, `EmailTurn`, `EmailList`) VALUES ('$User_Login','$User_Last','$User_First','$passhash', '$User_Email', 'America/New_York', -5,'$Date','$Date', 1, 1);|;
  	#if (my $sth = &DB_Call($db,$sql)) { 
    # Check for an existing account with this email or User ID before trying to create one
    my ($Dup_Email, $Dup_Login, $Existing_Login, $Existing_Password, $Existing_Email, $Existing_Status);
    my $sql = 'SELECT User_Login, User_Password, User_Email, User_Status FROM User WHERE User_Email=? OR User_Login=?;';
    if (my $sth = &DB_Call($db,$sql,$User_Email,$User_Login)) {
      while (my @row = $sth->fetchrow_array()) {
        my ($Row_Login, $Row_Password, $Row_Email, $Row_Status) = @row;
        if (lc($Row_Email) eq lc($User_Email)) {
          $Dup_Email = 1;
          ($Existing_Login, $Existing_Password, $Existing_Email, $Existing_Status) = ($Row_Login, $Row_Password, $Row_Email, $Row_Status);
        } else { $Dup_Login = 1; }
      }
      $sth->finish();
    }

    if ($Dup_Email) {
      if ($Existing_Status == -5) {
        # Account was created but never activated; send the activation link again
        print "<P>An account for $User_Email already exists, but has not been activated yet. The activation email has been sent again.\n";
        &send_activation($Existing_Login, $Existing_Password, $Existing_Email);
      } else {
        # Account exists; remind the user of their User ID
        print "<P>An account for $User_Email already exists. A reminder of your User ID has been sent to that address.\n";
        print qq|<P>You can <a href=$WWW_Scripts/index.pl?cp=login_page>Log In</a> or <a href=$WWW_Scripts/index.pl?cp=reset_user>Reset your password</a>.|;
        $Subject = $mail_prefix . 'Account Reminder';
        $Message = "\n\nA request was submitted to create a new account for this email address, but you already have one.\n";
        $Message .= "Your User ID is: $Existing_Login\n";
        $Message .= "If you have forgotten your password, you can reset it here:\n";
        $Message .= $WWW_HomePage . $WWW_Scripts . '/index.pl?cp=reset_user';
        $smtp = &Mail_Open;
        &Mail_Send($smtp, $Existing_Email, $mail_from, $Subject, $Message);
        &Mail_Close($smtp);
      }
      &LogOut(100,"Account creation for existing email $User_Email (existing User ID $Existing_Login, attempted $User_Login)",$LogFile);
    } elsif ($Dup_Login) {
      print "<P>The User ID $User_Login is already taken. Please go back and choose another.\n";
      &LogOut(100,"Account creation for existing User ID $User_Login",$LogFile);
    } else {
      $sql = qq|INSERT INTO User (`User_Login`, `User_Last`, `User_First`, `User_Password`, `User_Email`, `User_Timezone`, `User_Status`, `User_Creation`, `User_Modified`, `EmailTurn`, `EmailList`) VALUES (?,?,?,?,?,?,-5,?,?, 1, 1);|;
      if (my $sth = &DB_Call($db,$sql,$User_Login,$User_Last,$User_First,$passhash,$User_Email,$timezone,$Date,$Date)) {
        $sth->finish();
        print "<P>Done!  Check your email to activate your account. \n";
        &send_activation($User_Login, $passhash, $User_Email);
      } else {
        # Only send the activation email if the account was actually created
        print '<P>Error creating account. Please try again, or contact the site administrator.';
        &LogOut(10,"ERROR: Adding New User $User_Login $User_Email",$ErrorLog);
      }
    }
    &DB_Close($db);
  
  } else {
    # tell the user they screwed up
    print "<P>Sorry, but there was a problem with your submission:\n";
    print "<ul>\n";
    unless ($User_First) { print "<li>First Name is a required field.</li>\n"; }
    unless ($User_Last)  { print "<li>Last Name is a required field.</li>\n"; }
    unless ($User_Login) { print "<li>User ID is a required field.</li>\n"; }
    if ($User_Login && !$valid_login) { print "<li>User ID must be 3 to 25 letters, numbers, dots, dashes or underscores.</li>\n"; }
    unless ($User_Email) { print "<li>Email Address is a required field.</li>\n";}
    unless (($pass_len >= $min_password_length))  { print "<li>Password is a required field and at least $min_password_length characters.</li>\n";}
    if ($User_Email && !$valid_email) { print "<li>The email address you entered ( $User_Email ) does not detect as valid.</li>\n";  }
    print "</ul>\n";
    print "<P>Please try again!\n";
    &LogOut(100,"Account: User1: $User_First, User2: $User_Last, Login: $User_Login, Email: $User_Email, Pass length: " . $pass_len,$ErrorLog);
  }
}

sub send_activation {
  # Email the activation link for a pending (User_Status=-5) account
  my ($User_Login, $passhash, $User_Email) = @_;
  # Hash password before sending it back out
  my $hash = $passhash . $secret_key;
  my $tmphash = sha1_hex($hash);
  $Subject = $mail_prefix . 'Account Creation';
  $Message = "\n\nA request was submitted to create an account:\n";
  $Message .= "User ID: $User_Login\n";
  $Message .= "Email: $User_Email\n\n";
  $Message .= "To activate your account, select the link below:\n";
  $Message .= $WWW_HomePage . $WWW_Scripts . '/account.pl?action=activate_user&user=' . $User_Login . '&new=' . $tmphash;
  $smtp = &Mail_Open;
  &Mail_Send($smtp, $User_Email, $mail_from, $Subject, $Message); # email user
  &Mail_Send($smtp, $mail_from, $mail_from, $Subject, $Message); # notify site host
  &Mail_Close($smtp);
  &LogOut(100,"Add Mail sent to $User_Email",$LogFile);
}

sub activate_user {
  my $id;
  my ($User_ID, $User_Login, $User_Password, $User_Email);
  $submit_hash = $in{'new'};
  $submit_user = $in{'user'};
  $db = &DB_Open($dsn);
  # 240923
  #$sql = "SELECT User.User_ID, User.User_Login, User.User_Password, User.User_Email FROM User;";
  # Can only activate users that aren't active
  $sql = 'SELECT User.User_ID, User.User_Login, User.User_Password, User.User_Email, User.User_Timezone FROM User WHERE User_Status=-5;';
  if (my $sth = &DB_Call($db, $sql)) {
    while (my @row = $sth->fetchrow_array()) {
    	($User_ID, $User_Login, $User_Password, $User_Email, $User_Timezone) = @row;
       
    	# Hashing password with secret key
    	my $hash = $User_Password . $secret_key;
    	my $passhash = sha1_hex($hash);
    	&LogOut(401, "Attempting a match on A: $User_Login", $LogFile);
        
    	if ($passhash eq $submit_hash && $submit_user eq $User_Login) {
        $id = $User_ID;
       	&LogOut(200, "Activate user match success on $User_Login $id $User_ID", $LogFile);
      # Stop looping if a match is found
      } else { &LogOut(200, "Activate user match failed on $User_Login $id $User_ID", $LogFile); }
      if ($id) { last; }  # no need to keep going if there's a hit
    }
  }
	
  if ($id ne '') {
    &LogOut(100,"Account Activated for $User_Login",$LogFile);
    # Get the serial number for this user
    # which will be the serial number of the line of the corresponding User ID. 
    # We lose some this way, but we have 7 million so I think it will be ok. 
    my $user_serial;
    if (-f $File_Serials) { # If the serial file exists
      #open (IN_FILE,$File_Serials) || &LogOut(0,"Can\'t open Serials File $File_Serials",$ErrorLog);
      unless (open (IN_FILE,$File_Serials)) {
        &LogOut(0,"Can\'t open Serials File $File_Serials",$ErrorLog);
        return;
      }
      chomp(my @serials = <IN_FILE>);
		  close(IN_FILE);
      my $id_update = $User_ID + 1; 
      $user_serial = $serials[$id_update]; # to match line number of serial file
    } else { $user_serial="ERROR"; &LogOut(0,"Missing Serials File $File_Serials",$ErrorLog);}
    $Date =&GetTimeString();
    $userfile = substr(sha1_hex(time()), 5, 8); 
    #$sql = qq|UPDATE User SET User_Status=1, User_Modified='$Date', User_File='$userfile', User_Serial='$user_serial', CreateGame=1 WHERE User_ID=$id;|;
    $sql = qq|UPDATE User SET User_Status=1, User_Modified=?, User_File=?, User_Serial=?, CreateGame=1 WHERE User_ID=?;|;
    my $sth = &DB_Call($db,$sql,$Date,$userfile, $user_serial,$id);
    $sth->finish();
    # handy function - don't lose. 
    #	&print_redirect($cgi,$sessionid,$redirect);
    print "Account Activated for $User_Login" . ". Please Log In.";
  } else {
    print "User not found.\n";
    &LogOut(100,"Attempt to Activate non-existent account $id",$ErrorLog);
  }
  &DB_Close($db);
}

sub reset_user {
  my $id;
	print "<P>Reset of User Password......\n"; 
	&LogOut(100,"Password Reset for $in{'User_Login'}",$LogFile);
	$db = &DB_Open($dsn);
  # updated to only be active accounts
	#$sql = 'SELECT User_Login, User_ID, User_Email FROM User WHERE User_Status > 0;';
  $sql = 'SELECT User_Login, User_ID, User_Email, User_Password FROM User WHERE User_Status > 0;';
	# Check to be sure the account exists
  if (my $sth = &DB_Call($db, $sql)) {
    while (my @row = $sth->fetchrow_array()) {
        #($User_Login, $User_ID, $User_Email) = @row;
        ($User_Login, $User_ID, $User_Email, $User_Password) = @row;
        if ($User_Login eq $in{'User_Login'} && lc($User_Email) eq lc($in{'User_Email'})) {
            $id = $User_ID;
        }
        if ($id) { last; }
    }
    $sth->finish();
  }
  if ($id) { 
  	# Create new temporary password
  	#$temp = $id . $secret_key;
  	#$new_password = sha1_hex($temp);
    #$new_password = &random_token();
    $new_password = sha1_hex($id . $User_Password . $secret_key);
#   	$Date =&GetTimeString();
#   	# add new temporary password to database
#   	$sql = "UPDATE User SET User_Password=?, User_Status=2, User_Modified=? WHERE User_ID=?;";
#   	my $sth = &DB_Call($db,$sql,$new_password, $Date,$id);
#     $sth->finish();
  	if (my $sth = &DB_Call($db, "UPDATE User SET User_Status=2, User_Modified=? WHERE User_ID=?;", &GetTimeString(), $id)) { $sth->finish(); }
  	# Email new temporary password
  	$Subject = $mail_prefix . 'Password Reset Request';
  	$Message = "\n\nA request was submitted to reset your password for User ID: $in{'User_Login'}.\n";
  	$Message .= "To reset your password, select the link below:\n";
  	$Message .= "$WWW_HomePage$WWW_Scripts" . '/account.pl?action=reset_password&new=' . $new_password . '&user=' . $in{'User_Login'};
  	print "Sending email with a link to reset the password.\n";
  	$smtp = &Mail_Open;
  	&Mail_Send($smtp, $User_Email, $mail_from, $Subject, $Message);
  	&Mail_Close($smtp);
  	&LogOut(100,"Password Reset sent to $User_Email",$LogFile);
  	# set account to require a reset
  } else { print "$in{'User_Login'} does not exist or is not activated.\n"; 	&LogOut(100,"ERROR: $in{'User_Login'} does not exist or is not activated",$ErrorLog);  }
  &DB_Close($db);
}

sub reset_password {
	# need to not be able to get here without being logged in. 
  # Except that reset_user redirects to here after resetting a lost password
	$submit_hash = $in{'new'};
	$submit_user = $in{'user'};
	$db = &DB_Open($dsn);
	#$sql = "SELECT User.User_Login, User.User_ID, User.User_Password, User.User_Email FROM User;";
  $sql = "SELECT User.User_Login, User.User_ID, User.User_Password, User.User_Email FROM User WHERE User_Status=2;";

	if (my $sth = &DB_Call($db, $sql)) {
    while (my @row = $sth->fetchrow_array()) {
      ($User_Login, $User_ID, $User_Password, $User_Email) = @row;

      # Create the new password hash
      #$temp = $User_ID . $secret_key;
      #$new_password = sha1_hex($temp);

      # Check if the user login and password match
      #if ($User_Login eq $in{'user'} && $User_Password eq $new_password) {
      #if ($in{'new'} =~ /^[0-9a-f]{40}$/ && $User_Login eq $in{'user'} && $User_Password eq $in{'new'}) {
      if ($in{'new'} =~ /^[0-9a-f]{40}$/ && $User_Login eq $in{'user'} && sha1_hex($User_ID . $User_Password . $secret_key) eq $in{'new'}) {
        $id = $User_ID;
      }
      if ($id) { last; }  # Exit the loop if a match is found
    }
    $sth->finish();
  }
	&DB_Close($db);
	if ($id) {
print <<eof;
<td>
<FORM name="login" method="$FormMethod" action="$WWW_Scripts/account.pl" onsubmit="document.getElementById('User_Password').value = hex_sha1(document.getElementById('pass_temp').value); document.getElementById('pass_len').value = document.getElementById('pass_temp').value.length;">
<input type="hidden" name="action" value="reset_password2">
<input type="hidden" name="User_Login" value="$User_Login">
<br>Enter new password (at least $min_password_length characters): <input type=password id="pass_temp">
<input type="hidden" name="User_Password" id="User_Password">
<input type="hidden" name="pass_len" id="pass_len">
<input type="hidden" name="Old_Password" value="$in{'new'}">
<input type=submit name="Submit" value="Reset Password">
</FORM>
</td>
eof
	} else {
		print "<td>Account does not exist. How did that happen?</td>\n";
		&LogOut (100,"Invalid attempt to reset password $in{'user'}",$LogFile);
	}
}

sub reset_password2 {
	$db = &DB_Open($dsn);
	#$sql = "SELECT User_Login, User_Password, User_ID, User_Email FROM User;";
  $sql = "SELECT User_Login, User_Password, User_ID, User_Email FROM User WHERE User_Status=2;";
	if (my $sth = &DB_Call($db, $sql)) {
    while (my @row = $sth->fetchrow_array()) {
        ($User_Login, $User_Password, $User_ID, $User_Email) = @row;
        # Check if the user login and old password match
        #if ($User_Login eq $in{'User_Login'} && $User_Password eq $in{'Old_Password'}) {
        # Check if the user login and old password (the reset token) match
        #if ($in{'Old_Password'} =~ /^[0-9a-f]{40}$/ && $User_Login eq $in{'User_Login'} && $User_Password eq $in{'Old_Password'}) {
        if ($in{'Old_Password'} =~ /^[0-9a-f]{40}$/ && $User_Login eq $in{'User_Login'} && sha1_hex($User_ID . $User_Password . $secret_key) eq $in{'Old_Password'}) {
          $id = $User_ID;
        }
        if ($id) { last; }  # Exit the loop if a match is found
    }
    $sth->finish();
  }
  
  my $pass_len = ($in{'pass_len'} =~ /^\d+$/) ? $in{'pass_len'} : 0;
	if ($id && !($in{'User_Password'} =~ /^[0-9a-f]{40}$/ && $pass_len >= $min_password_length)) {
		print "<P><font color=red>Password not changed. It must be at least $min_password_length characters. Use your browser's Back button and try again.</font>\n";
		&DB_Close($db);
		return;
	}
	if ($id) {
		$new_password = $in{'User_Password'};
		$hash = $new_password . $secret_key;
		$userhash = sha1_hex($hash); 
		$Date = &GetTimeString();
		$sql = "UPDATE User SET User_Password=?, User_Status=1, User_Modified=? WHERE User_ID=?;";
		my $sth = &DB_Call($db,$sql,$userhash,$Date,$id);
    $sth->finish(); 
		print "Password Updated for $in{'User_Login'}.";		
	} else {
		$log = "Failure to update password for $in{'User_Login'}";
		print $log;
		&LogOut(10,$log,$LogFile);
	}
	&DB_Close($db);	
}

# sub change_password {
#   my ($session) = @_;
# 	$Date =&GetTimeString();
# 	$userid=$session->param("userid");
# 	$User_Login = $session->param("userlogin");
# 	$User_Email = $session->param("email");
# 	$new_password = $in{'User_Password'};
# 	$hash = $new_password . $secret_key;
# 	$userhash = sha1_hex($hash); 
# 	$db = &DB_Open($dsn);
# 	$sql = qq|UPDATE User SET User_Password=?, User_Modified=?  WHERE User_ID=?;|;
# 	my $sth = &DB_Call($db,$sql,$userhash,$Date,$userid);
#   $sth->finish();
# 	print "Password changed for $userid\n";
#   &DB_Close($db);
# }

sub login {
#	use Captcha::reCAPTCHA;
#	my $c = Captcha::reCAPTCHA->new;
#	$challenge = $in{'recaptcha_challenge_field'};
#	$response = $in{'recaptcha_response_field'};
# 	my $result = $c->check_answer(
#        '6LcjY7oSAAAAAEA5jB6e9Ku4z64SISeDVXSRjXmA ', $ENV{'REMOTE_ADDR'},
#        $challenge, $response
#	);
#     if (!( $result->{is_valid} )) {
#         # Error
#         $error = $result->{error};
# 		&LogOut(200,"Login user reCaptcha failed on $User_Login: $error",$LogFile);
# 		die;
#     }
#    else {
  $submit_hash = $in{'User_Password'};
  $submit_user = $in{'User_Login'};
  #240923
  # Can only log in fron an active account
  #$sql = "SELECT * FROM User;";
  $db = &DB_Open($dsn);
#   $sql = "SELECT User_ID, User_Login, User_Password, User_Email, User_Timezone FROM User WHERE User_Status > 0;";
#   if (my $sth = &DB_Call($db, $sql)) {
#   	while (my @row = $sth->fetchrow_array()) {
#   	  ($User_ID, $User_Login, $User_Password, $User_Email, $User_Timezone) = @row;
#       # Hashing the submitted password with the secret key
#       $hash = $submit_hash . $secret_key;
#       $passhash = sha1_hex($hash);
#       &LogOut(300, "Attempting a match on B: $User_Login", $LogFile);
#       # Check for a match
#       if ($User_Password eq $passhash && $submit_user eq $User_Login) {
#         $id = $User_ID;
#         &LogOut(200, "Login user match success on $User_Login", $LogFile);
#       } else {
#         &LogOut(401, "Login user match failed on $User_Login", $LogFile);
#       }
#       if ($id) { last; }  # Exit the loop if a match is found
#     }
#     $sth->finish();
#   }
  # Look up only the account being logged into
  $sql = "SELECT User_ID, User_Login, User_Password, User_Email, User_Timezone FROM User WHERE User_Status > 0 AND User_Login = ?;";
  if (my $sth = &DB_Call($db, $sql, $submit_user)) {
    $passhash = sha1_hex($submit_hash . $secret_key);
        while (my @row = $sth->fetchrow_array()) {
          ($User_ID, $User_Login, $User_Password, $User_Email, $User_Timezone) = @row;
      # The database match ignores case, so check the exact name here too
      if ($User_Password eq $passhash && $submit_user eq $User_Login) {
        $id = $User_ID;
        &LogOut(200, "Login user match success on $User_Login", $LogFile);
        last;
      }
    }
    $sth->finish();
  }
  unless ($id) { &LogOut(200, "Login failed for $submit_user", $LogFile); }

  if ($id) { if (my $sth = &DB_Call($db, "UPDATE User SET User_Status=1 WHERE User_ID=? AND User_Status=2;", $id)) { $sth->finish(); } }
  &DB_Close($db);	
  if ($id) {
    &LogOut(100,"$submit_user Logged In",$LogFile);
    my $cgi = CGI->new;
    my $cookie = $cgi->cookie('TotalHost');  # Get the cookie information
    my $session = CGI::Session->new("driver:File", $cookie, {Directory=>"$Dir_Sessions"});
    my $sessionid = $session->id;
    $session->param("logged-in", 1);
    $session->param("userid", $User_ID);
    $session->param("userlogin", $User_Login);
    $session->param("email", $User_Email);
    $session->param("timezone", $User_Timezone);
		$redirect = $WWW_Scripts . '/page.pl?lp=profile_game&cp=show_first_game&rp=my_games';
		&print_redirect($cgi,$sessionid,$redirect);
  } else {
    &LogOut(100,"$submit_user failed to Log In",$LogFile);
    my $cgi = CGI->new;
    print $cgi->redirect( -URL => "$WWW_Scripts/account.pl?action=login_fail");
  }
}

sub logout { 
	my ($cgi, $session) = @_; # receive two args
    $session->clear("logged-in");
    $cookie = $cgi->cookie
       (-NAME	=>	'TotalHost', 
	    -VALUE	=>	"", 
        -PATH => '/',
	    -EXPIRES=>	"+3M",
	   );
    print $cgi->redirect( -URL => "$WWW_Scripts/index.pl", -cookie=> "$cookie");
}

sub logoutfull { 
	my ($cgi, $session) = @_; # receive two args
    $session->clear("logged-in");
	$session->delete();
    $cookie = $cgi->cookie
       (-NAME	=>	'TotalHost', 
	    -VALUE	=>	"", 
        -PATH => '/',
	    -EXPIRES=>	"-1M",
	   );
    print $cgi->redirect( -URL => "$WWW_Scripts/index.pl", -cookie=> "$cookie");
}
