# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# NovaSoundOutput.ps1 [-Name <part of the name>] [-List] [-Mute | -Unmute] [-All]
# Which output Windows plays to. With no arguments: HDMI, else the USB-C monitor, else the headphones. Windows remembers
# the order and follows it when a monitor is plugged in or pulled, so once is enough. Windows on its own picks the
# headphone jack, which is always listed because the board cannot tell whether something is plugged in.
# -Name: only makes that output the default. -Mute, -Unmute: only that, for the default output, with -All for each one.
# Exit code: 0 done, 2 no such output (nothing changed), 1 failed.
param([string]$Name = '', [switch]$List, [switch]$Mute, [switch]$Unmute, [switch]$All)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace NovaSound {
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Enumerator {}
[ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")] class PolicyConfig {}
[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IEnumerator {
  void EnumAudioEndpoints(int flow, int states, out ICollection c); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice d);
  [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IDevice d); }
[ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICollection {
  void GetCount(out uint n); void Item(uint i, out IDevice d); }
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IDevice {
  void Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); void OpenPropertyStore(int access, out IStore s);
  void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id); void GetState(out int state); }
[StructLayout(LayoutKind.Sequential)] struct Key { public Guid Id; public int Pid; }
[StructLayout(LayoutKind.Explicit, Size = 24)] struct Value { [FieldOffset(0)] public short Type; [FieldOffset(8)] public IntPtr Text; }
[ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IStore {
  void GetCount(out int n); void GetAt(int i, out Key k); void GetValue(ref Key k, out Value v); }
[ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IVolume {   // to GetMute
  void a(); void b(); void c(); void d(); void e(); void f(); void g(); void h(); void i(); void j(); void k();
  void SetMute([MarshalAs(UnmanagedType.Bool)] bool on, IntPtr context); void GetMute([MarshalAs(UnmanagedType.Bool)] out bool on); }
// What the sound settings themselves use; only SetDefaultEndpoint is called, the ten before it hold its place.
[ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IPolicyConfig {
  void a(); void b(); void c(); void d(); void e(); void f(); void g(); void h(); void i(); void j();
  [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role); }
public static class Output {
  static IEnumerator New() { return (IEnumerator)new Enumerator(); }
  public static string[][] All() {                      // id, name, state (1 there, 8 nothing plugged in) of each output
    var l = new List<string[]>(); ICollection c; New().EnumAudioEndpoints(0, 1 | 8, out c); uint n; c.GetCount(out n);
    for (uint i = 0; i < n; i++) { IDevice d; IStore s; string id; Value v; int st; c.Item(i, out d); d.GetState(out st); d.GetId(out id); d.OpenPropertyStore(0, out s);
      var k = new Key { Id = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), Pid = 14 }; s.GetValue(ref k, out v);
      l.Add(new[] { id, v.Type == 31 ? Marshal.PtrToStringUni(v.Text) : "", st.ToString() }); }
    return l.ToArray(); }
  public static string Default(int role) { IDevice d; string id; if (New().GetDefaultAudioEndpoint(0, role, out d) != 0) return ""; d.GetId(out id); return id; }
  public static bool Mute(string id, bool on) { IDevice d; object o; Guid g = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
    if (New().GetDevice(id, out d) != 0) throw new Exception("no such output");
    d.Activate(ref g, 23, IntPtr.Zero, out o); var v = (IVolume)o; v.SetMute(on, IntPtr.Zero); bool now; v.GetMute(out now); return now; }
  public static int Set(string id) { var p = (IPolicyConfig)new PolicyConfig(); for (int r = 0; r < 3; r++) { int hr = p.SetDefaultEndpoint(id, r); if (hr != 0) return hr; } return 0; }
}}
'@
$outputs = [NovaSound.Output]::All()
$now = [NovaSound.Output]::Default(0)
if ($List) {
    foreach ($o in $outputs) { '{0} {1}{2}' -f $(if ($o[0] -eq $now) { '*' } else { ' ' }), $o[1], $(if ($o[2] -ne '1') { ' (nothing plugged in)' }) }
    exit 0
}
if ($Mute -or $Unmute) {
    $bad = 0
    foreach ($o in $outputs | Where-Object { $All -or $_[0] -eq $now }) {
        try { "Sound: $($o[1]) muted: $([NovaSound.Output]::Mute($o[0], [bool]$Mute))" }
        catch { "Sound: $($o[1]) keeps its setting ($($_.Exception.InnerException.Message))"; if ($o[2] -eq '1') { $bad++ } }
    }
    exit [int]($bad -gt 0)
}
# The last one set ranks highest. HDMI three times: Windows lifts an unplugged output that ranks above the present default along
# with the new one, so the USB-C monitor would stay above HDMI after one, for calls after two (seen on the board in MMDevices, Level:0).
$order = @(foreach ($n in $(if ($Name) { , $Name } else { 'USB-C', 'HDMI', 'HDMI', 'HDMI' })) { $outputs | Where-Object { $_[1] -like "*$n*" } | ForEach-Object { , $_ } })
if (-not $order.Count) { "Sound: no output named '$Name'; the default stays as it is."; exit 2 }
$failed = 0
foreach ($o in $order) {
    $hr = [NovaSound.Output]::Set($o[0])
    if ($hr) { 'Sound: {0} was not set (0x{1:x8}, state {2})' -f $o[1], $hr, $o[2]; if ($o[2] -eq '1') { $failed = 1 } }
}
$want = @($order | Where-Object { $_[2] -eq '1' })[-1]
if ($want) {
    $bad = @(0..2 | Where-Object { [NovaSound.Output]::Default($_) -ne $want[0] })
    if ($bad.Count) { "Sound: $($want[1]) is not the default (roles $($bad -join ','))."; exit 1 }
    "Sound: $($want[1]) is the default output."
}
exit $failed
