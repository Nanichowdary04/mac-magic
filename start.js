// Starts one of the tools without a window: wscript start.js MusicDot
var shell = new ActiveXObject("WScript.Shell"), files = new ActiveXObject("Scripting.FileSystemObject");
var tool = WScript.Arguments(0), base = files.GetParentFolderName(WScript.ScriptFullName) + "\\" + tool;
var script = base + ".ps1", program = base + ".exe";
// Runs PowerShell directly (hidden) so paths with spaces and both Windows 10 & 11 work reliably.
var slow = 'powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + script + '"';

function log(text, fresh) {
    try { var f = files.OpenTextFile(base + ".log", fresh ? 2 : 8, true); f.WriteLine(new Date().toLocaleString() + "  " + text); f.Close(); } catch (e) { }
}
// The ready-made program needs no PowerShell, which can take a minute to load right after signing in.
// The script does the same and makes the program again, so it is used when the script was changed or the program does not run.
function ready() {
    try { return Number(files.GetFile(program).DateLastModified) === Number(files.GetFile(script).DateLastModified); } catch (e) { return false; }
}
// Runs again after the task's direct start of the program, to pick up from there if that failed. Not after the user chose Quit.
var quit = false;
if (WScript.Arguments.length > 1) try { var mark = files.GetFile(base + ".quit"); quit = new Date() - new Date(mark.DateLastModified) < 60000; mark.Delete(); } catch (e) { }
if (quit) WScript.Quit(0);
log("starting", true);
for (var tries = 1; tries <= 120; tries++) {
    var code, quick = tries <= 5 && ready();
    log("try " + tries + (quick ? ": program" : ": script"));
    try { code = shell.Run(quick ? '"' + program + '"' : slow, 0, true); } catch (e) { code = e.number; }
    log("try " + tries + " ended with " + code);
    if (code === 0) break;
    // In the first seconds after a full restart Windows cannot open a console yet and conhost fails; an ordinary console start makes Windows load what it needs.
    if (!quick) try { shell.Run("cmd.exe /c exit", 0, true); } catch (e) { }
    WScript.Sleep(quick ? 50 : 500);
}
