OpenSSH Server on the Indiedroid Nova
=================================

This image has no SSH server unless it was built with --ssh-key. Nothing
listens on the network until you turn it on yourself.

Exception: an image built with a key already in this folder (nova_ed25519.pub)
turns SSH on by itself at the first sign-in, for that key only.

To turn it on with your own key (recommended; password login stays off):
  1. Copy your ed25519 public key into this folder and name it
     nova_ed25519.pub (one line starting with "ssh-ed25519").
  2. Right-click Enable-NovaSsh.cmd, Run as administrator.
     It allows only that key, starts sshd at every boot, opens TCP 22 to the
     local network only, and prints the address to connect to.

To turn it off again: from an administrator prompt in this folder run
  Enable-NovaSsh.cmd -Disable
