#ifndef AppVersion
  #define AppVersion "0.4.2"
#endif

[Setup]
AppId={{32B65441-C625-4137-9ABA-7D1962B536F4}
AppName=Forever AH Monitor
AppVersion={#AppVersion}
AppPublisher=Forever AH
DefaultDirName={localappdata}\Programs\Forever AH Monitor
DefaultGroupName=Forever AH Monitor
DisableProgramGroupPage=yes
DisableDirPage=no
DisableWelcomePage=no
UsePreviousAppDir=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
WizardStyle=modern
WizardSizePercent=110
OutputDir=..\dist
OutputBaseFilename=Forever-AH-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
SetupLogging=yes
CloseApplications=no
RestartApplications=no
UninstallDisplayName=Forever AH Monitor
UninstallDisplayIcon={app}\runtime\python.exe
SetupMutex=ForeverAHMonitorSetup

[Tasks]
Name: desktopicon; Description: "Create a &desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\.build\payload\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "app-marker.txt"; DestDir: "{app}"; DestName: ".forever-ah-app"; Flags: ignoreversion uninsneveruninstall; AfterInstall: ConnectAddon

[Icons]
Name: "{group}\Forever AH Monitor"; Filename: "{app}\start.cmd"; WorkingDir: "{app}"; Comment: "Check EU PvP Alliance auctions every minute"
Name: "{group}\Set up API credentials"; Filename: "{app}\setup.cmd"; WorkingDir: "{app}"
Name: "{group}\Read setup instructions"; Filename: "{app}\SETUP-README.txt"
Name: "{autodesktop}\Forever AH Monitor"; Filename: "{app}\start.cmd"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\SETUP-README.txt"; Description: "Open the README: API setup and how to use the app"; Flags: postinstall shellexec skipifsilent runasoriginaluser

[Code]
var
  WoWPage: TInputDirWizardPage;
  AddonsPath: String;
  AddonConnected: Boolean;

function WinGetTempFileName(PathName, Prefix: String; Unique: Cardinal; Buffer: String): Cardinal;
  external 'GetTempFileNameW@kernel32.dll stdcall';

function InitializeSetup: Boolean;
var
  Title, MessageText: String;
  Dialog: Variant;
  Response: Integer;
begin
  Result := True;
  if not WizardSilent then Exit;
  if ExpandConstant('{param:FAHAPPROVEDVERSION|}') = '{#AppVersion}' then Exit;
  Result := False;
  Title := 'Forever AH Monitor update';
  MessageText := 'Install Forever AH Monitor {#AppVersion} and its WoW addon now?' + #13#10#13#10 +
    'Your current monitor paused after downloading this update. It will restart after your choice.' + #13#10#13#10 +
    'Yes: Update both. Type /reload in WoW afterwards.' + #13#10 +
    'No: Keep your current version. The old monitor may report a failed update and ask again later.' + #13#10#13#10 +
    'No response within 90 seconds keeps your current version.';
  try
    Dialog := CreateOleObject('WScript.Shell');
    Response := Dialog.Popup(MessageText, 90, Title, MB_YESNO or MB_DEFBUTTON2 or $10000);
    Result := Response = IDYES;
  except
    Result := False;
  end;
  if not Result then Log('Update cancelled: explicit approval not received.');
end;

function CleanPath(Value: String): String;
begin
  Value := Trim(Value);
  if (Length(Value) > 1) and (Value[1] = '"') and (Value[Length(Value)] = '"') then
    Value := Copy(Value, 2, Length(Value) - 2);
  Result := RemoveBackslashUnlessRoot(ExpandFileName(Value));
end;

function ForeverRoot(Value: String): String;
var
  Candidate: String;
begin
  Result := '';
  if Trim(Value) = '' then Exit;
  Candidate := CleanPath(Value);
  if CompareText(ExtractFileName(Candidate), 'AddOns') = 0 then
    Candidate := ExtractFileDir(Candidate);
  if CompareText(ExtractFileName(Candidate), 'Interface') = 0 then
    Candidate := ExtractFileDir(Candidate);
  if CompareText(ExtractFileName(Candidate), '_forever_') <> 0 then
    Candidate := AddBackslash(Candidate) + '_forever_';
  if FileExists(AddBackslash(Candidate) + 'Wow.exe') then
    Result := Candidate;
end;

function IsInside(Path, Parent: String): Boolean;
begin
  Path := Lowercase(AddBackslash(CleanPath(Path)));
  Parent := Lowercase(AddBackslash(CleanPath(Parent)));
  Result := Copy(Path, 1, Length(Parent)) = Parent;
end;

function FolderHasFiles(Path: String): Boolean;
var
  FindRec: TFindRec;
begin
  Result := False;
  if FindFirst(AddBackslash(Path) + '*', FindRec) then
  begin
    try
      repeat
        if (FindRec.Name <> '.') and (FindRec.Name <> '..') then
        begin
          Result := True;
          Exit;
        end;
      until not FindNext(FindRec);
    finally
      FindClose(FindRec);
    end;
  end;
end;

function IsOurApp(Path: String): Boolean;
begin
  Result := FileExists(AddBackslash(Path) + '.forever-ah-app') or
    (FileExists(AddBackslash(Path) + 'app.py') and
     FileExists(AddBackslash(Path) + 'price_export.py') and
     FileExists(AddBackslash(Path) + 'start.cmd') and
     FileExists(AddBackslash(Path) + 'addon\ForeverAH\ForeverAH.toc'));
end;

function AppPathError: String;
var
  AppPath: String;
begin
  Result := '';
  AppPath := CleanPath(WizardDirValue);
  if (AppPath = ExtractFileDrive(AppPath) + '\') or
    IsInside(AppPath, ExpandConstant('{win}')) then
    Result := 'Choose a separate folder for Forever AH Monitor, such as the default or a new Desktop folder.'
  else if DirExists(AppPath) and FolderHasFiles(AppPath) and not IsOurApp(AppPath) then
    Result := 'This folder contains unrelated files. Choose a new empty folder or an existing Forever AH Monitor installation.';
end;

function WoWPathError: String;
var
  Root, Destination, AppPath: String;
begin
  Result := '';
  Root := ForeverRoot(WoWPage.Values[0]);
  if Root = '' then
  begin
    Result := 'Select your WoW Forever installation. It must contain _forever_\Wow.exe. You can choose World of Warcraft, _forever_, Interface, or AddOns.';
    Exit;
  end;
  AddonsPath := AddBackslash(Root) + 'Interface\AddOns';
  Destination := AddBackslash(AddonsPath) + 'ForeverAH';
  AppPath := CleanPath(WizardDirValue);
  if IsInside(AppPath, Root) or IsInside(Root, AppPath) then
    Result := 'Keep the app folder separate from the WoW game folder.'
  else if DirExists(Destination) and not FileExists(AddBackslash(Destination) + '.forever-ah-monitor') then
    Result := 'A different or unmarked ForeverAH addon already exists in this game folder. Setup will not overwrite it. Choose the correct WoW folder or move that addon aside yourself.';
end;

function WriteAccessError(Path, Description: String): String;
var
  Existing, Parent, Probe: String;
begin
  Result := '';
  Existing := Path;
  while not DirExists(Existing) do
  begin
    Parent := ExtractFileDir(Existing);
    if Parent = Existing then Break;
    Existing := Parent;
  end;
  Probe := '';
  try
    Probe := StringOfChar(#0, 260);
    if WinGetTempFileName(Existing, 'FAH', 0, Probe) = 0 then
    begin
      Probe := '';
      Result := 'Your Windows account cannot write to the ' + Description + '. Choose a writable location. Setup does not change game-folder permissions.';
    end
    else
      SetLength(Probe, Pos(#0, Probe) - 1);
  except
    Result := 'Your Windows account cannot write to the ' + Description + '. Choose a writable location. Setup does not change game-folder permissions.';
  end;
  if Probe <> '' then DeleteFile(Probe);
end;

procedure InitializeWizard;
var
  DefaultWoW: String;
begin
  WizardForm.ReadyMemo.WordWrap := True;
  WoWPage := CreateInputDirPage(wpSelectDir, 'Select WoW Forever folder',
    'Where is World of Warcraft installed?',
    'Select World of Warcraft, its _forever_ folder, or the Forever Interface\AddOns folder. Setup installs the ForeverAH addon there.',
    False, '');
  WoWPage.Add('WoW &folder:');
  DefaultWoW := GetPreviousData('WoWFolder', ExpandConstant('{pf32}\World of Warcraft'));
  WoWPage.Values[0] := ExpandConstant('{param:WOWPATH|' + DefaultWoW + '}');
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Problem: String;
begin
  Result := True;
  Problem := '';
  if CurPageID = wpSelectDir then Problem := AppPathError;
  if CurPageID = WoWPage.ID then Problem := WoWPathError;
  if Problem <> '' then
  begin
    SuppressibleMsgBox(Problem, mbError, MB_OK, IDOK);
    Result := False;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := AppPathError;
  if Result = '' then Result := WoWPathError;
  if Result = '' then Result := WriteAccessError(WizardDirValue, 'app folder');
  if Result = '' then Result := WriteAccessError(AddBackslash(AddonsPath) + 'ForeverAH', 'ForeverAH addon folder');
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo, MemoTypeInfo,
  MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
begin
  Result := 'App folder:' + NewLine + Space + WizardDirValue + NewLine + NewLine +
    'WoW addon folder:' + NewLine + Space + AddBackslash(AddonsPath) + 'ForeverAH' +
    NewLine + NewLine + MemoTasksInfo + NewLine + NewLine +
    'After installation, run setup.cmd to enter your own Blizzard API credentials. The README explains each step.';
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'WoWFolder', WoWPage.Values[0]);
end;

procedure ConnectAddon;
var
  ExitCode: Integer;
  Parameters, MonitorDataDir: String;
begin
  if not ForceDirectories(AddonsPath) then
    RaiseException('Could not create the selected Forever AddOns folder. Check write permissions.');
  Parameters := '-X utf8 "' + ExpandConstant('{app}\app.py') +
    '" --install-addon "' + AddonsPath + '"';
  MonitorDataDir := ExpandConstant('{param:MONITORDATADIR|}');
  if MonitorDataDir <> '' then
    Parameters := Parameters + ' --data-dir "' + CleanPath(MonitorDataDir) + '"';
  if not Exec(ExpandConstant('{app}\runtime\python.exe'), Parameters,
    ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, ExitCode) then
    RaiseException('Could not run addon setup. Installation did not finish.');
  if ExitCode <> 0 then
    RaiseException('Addon setup failed (exit ' + IntToStr(ExitCode) +
      '). Check the selected game folder and its permissions. Installation did not finish.');
  AddonConnected := True;
end;

function GetCustomSetupExitCode: Integer;
begin
  { An AfterInstall script exception can otherwise leave Setup returning zero. }
  if AddonConnected then Result := 0 else Result := 1;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = wpFinished) and not AddonConnected then
  begin
    WizardForm.FinishedLabel.Caption := 'App files were copied, but addon setup did not finish.' + #13#10#13#10 +
      'Check the reported error, then rerun the installer with the correct writable WoW folder.';
    Exit;
  end;
  if CurPageID = wpFinished then
    WizardForm.FinishedLabel.Caption := 'The app and ForeverAH addon are installed.' + #13#10#13#10 +
      'Next: open setup.cmd in the app folder to configure your Blizzard API credentials, then start.cmd to begin monitoring.' + #13#10#13#10 +
      'Restart WoW once to discover a newly installed addon. The README below walks you through setup.';
end;
