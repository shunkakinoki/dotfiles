# SSH public keys for all machines.
# Single source of truth shared by per-host secrets.nix files and any
# activation script that needs to authorize cross-host access.
{
  galactica = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEKze2jlpV7SyTKA2ezqbumpCiDn+5Sj4z5SxrqfzesX shunkakinoki@gmail.com";
  beskar = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB9pDGXR5yQXACL6z8Bs8tVX/5Cjhu8dJMMh2Zlo0brP root@beskar-fleet-20261109";
  kyber = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP5uaqIon7toeaRZw5ibgS2TN+zvs7IZORky8kMnb6xh ubuntu@kyber-20261208";
  matic = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOsMGpqklcznrSAH/TiGvcJoHEF4hyf5yiRz9MDjVVUj skakinoki@matic";
  kamino1 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJnhdnehXGjNR+zRORaap4JYCwnRJtUgKgkTLbZ5x+1I root@kamino1";
  kamino2 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA3VU0CIet9SStRUdhVKR3SFxGwK9fAyRiX6WIOts6TD root@kamino2";
  kamino3 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH9Vi2pvLR8j52bHJlZ3ghT1n+c5QugN3TQuqBIHJCOG root@kamino3";
  kamino4 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGXNZvPW1xedam57pTusOs1Pwsfbcs6OiAweb7f7TGr4 root@kamino4";
  kamino5 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICtqqndnmPZKn3l6bNo34GutU4eCQMDn4AC57lh15TTR root@kamino5";
  kamino6 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK2F6w6n8+6PxxukjZfvWL3Fnozhq7PXJJXI1D1C4Dkm root@kamino6";
  kamino7 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAurx8K6kgs4Z11raw3DG55MYxGuSufQaEzr8VlpOEg3 root@kamino7";
  kamino8 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA4mNWFWnMhc0z5rULdyFRAO23Tv1ZJnoPJZ0h5hzDA4 root@kamino8";
  kamino9 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOsllS0QFdgTWxKPAlbeEC92hjGY8cED919xhv+rzBDw root@kamino9";
  kamino10 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKMKpMengL6AHImgSjHZkt8ixgt7oypj/FOaKQWF4rOD root@kamino10";
}
