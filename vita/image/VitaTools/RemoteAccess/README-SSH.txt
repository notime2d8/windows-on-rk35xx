OpenSSH Server on the RG Vita Pro
=================================

No SSH server is in this image unless it was built with --ssh-key. Nothing
listens on the network until you turn it on yourself.

An image built with --ssh-key has the key in this folder (vita_ed25519.pub) and
turns SSH on by itself at the first sign-in, for that key only.

To turn it on with your own key (recommended; password login stays off):
  1. Copy your ed25519 public key into this folder and name it
     vita_ed25519.pub (one line starting with "ssh-ed25519").
  2. Right-click Enable-VitaSsh.cmd, Run as administrator.
     It allows only that key, starts sshd at every boot, opens TCP 22 to the
     local network only, and prints the address to connect to.

To turn it off again: from an administrator prompt in this folder run
  Enable-VitaSsh.cmd -Disable
