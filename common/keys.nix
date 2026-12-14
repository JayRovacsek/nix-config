_: {
  alakazam-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHgrpRFIlKeLSNGKK+8FyUVnQadT4agPLJEWYxzXtm7I";
  alakazam-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPWwdZf437XtDa6k9iAd+lFEx4GT1+8a8+xHIAWjK/ij";
  bellsprout-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOwxbBrJzwiRbDTs74Q+JNc5o2onsyLhPSMmEHPSqz7v";
  bellsprout-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINl+Z0ktim7Bk1/vVIkjuCCrNnkBj8M3cczKNnF0HAur";
  butterfree-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMMhaUTq/uH3v4Lbvvlzs/DbOOdor05zh8QQbYT6tXJH";
  butterfree-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN91eU5FwAiw6MbRHWM5E6KkhKtozwAUXpXWMjA9TSKf";
  cloyster-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPQ21VClnfXMtjwY/zXIq0+TnmuCGMc3CmQUcrf13ATs";
  cloyster-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDRcJzoDLFX8R1YP6CRuRwe6Ce1wGsXtE9jr8fC95Ayy";
  diglett-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFUaA5BVcUNv2BPcKdE8tYZa39erS+t97Ak0VKnKoubl";
  diglett-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOcKUbT/+sIPYJZutZRzRanEie9lZfONJxV//BviWBjV";
  ditto-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH+fZbz8yHI98M+i0UUBvbhRApSO3/9ABlEkSSEWR+we ";
  ditto-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL8EPi0W9g7p3ScLl8AuQqJffVFxjTdkqWGMUJncwYqE";
  dragonite-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF2CSWueS+djyHYR+LbAn1KzHbxUavKUV70UEhqHukwP";
  dragonite-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDhfKFvI4K2QeEA5cMYc0jVGFwAuhV4r6AQR5qudMcDz";
  gastly-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICTPHiriNfkG8xwbQxhB04/xhe2PrfobHxoZtqH8quNl";
  gastly-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEpnckiLeMt47JxwfUUrDaG/e7yYWgVoxIlgG/EZBuy+";
  # Hardware-token identities (physical keys) used as agenix recipients
  # fleet-wide; canonical copies of the values previously inlined in
  # secrets/ssh/default.nix. missingno demonstrably decrypts secrets
  # addressed to these (builder-id-ed25519.age via modules/remote-builds),
  # which makes them the correct recipient set for missingno-consumed
  # secrets until its own host key can be harvested on-site (runbook §a).
  hardware-token-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOigle2qwhrp1vOybRZlu4k3azwHA1/s61bjaDa54J9f";
  hardware-token-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBlEvnIWwozY75HIpf/0ZPIjkkDk47uCL1nhqdDHUpED";
  igglybuff-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICpveJK04VEhTAUPKglsuQO17iBaRAztqAy+UeafheZ6";
  igglybuff-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH3dl4hNR2FXjE30TXVCTNMF38NYZ49D6dogM2b08dJq";
  jay-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGmCaNc3S5RyUfhYFh+vc7orsxZ+6seVeofK/HzhONvR";
  jay-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHZMzOaEIyOPtJiGb72nkiW+E3C+ex4Pu92tdBuLxUmw";
  jigglypuff-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILrdlArx15OrZAvfHfv0q5USrZCX201CkqhT7QIaSUqu";
  jigglypuff-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB9NUHTVu238jt1fpMQj2mw3PSVH+kJ6izJsAx80Cpjs";
  machop-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA139Ww8h115z6OtNufgPG5ccEVJAyQo9bcx2faIgHJE";
  machop-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIhb+6q9zFt2CJDst0IzVyTYZ4SwaDLG449WGXy6Creo";
  magikarp-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJlM7EvC9Idwvxbnm1VdLRWZz2tztDa9LTj7klBJHRtz";
  magikarp-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGie4HUA/pXtJEylfKzju6tZ99wtX/+hNLIUNey8qmZP";
  mankey-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKIvuRVgU7WyLR6e06pEdHXLKQVlMM1IapvsoSNr2cup";
  mankey-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIYv3JkdA4Az7oXHwRbHlHvKzJeM/FNrLQ3iLDpO+WQV";
  meowth-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJSzFFatFb5fgnV2+SLX6G8Y5nqMJdQIdMZRP4F/CkM/";
  meowth-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAHayxWfHkHLY1xhtJIjOw0uJt7qxmW1HvJC7rK3mvWD";
  mew-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBmb9/gMTX26gwBZ2fNKlysvfviHMhhHtExtE7b2At+/";
  mew-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPZcREf2P5qDpp53spwDUStPZGY9Dfi5YkX2mvIW1ZIU";
  mr-mime-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMBNKECEd4c2OO3tFupNstd8K9W0ymhGuHf4/6KS0AOJ";
  mr-mime-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINLtBOrcYl+6pFXo7bfU3P/eYFPWDqy6c1KTM72nqELy";
  nidoking-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICIIVD2oFMKYlSME0tbx+AYwlDkSeuWebNorCAFaL5N+";
  nidoking-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOK1k3PUGL+b63FobeHSztd/H5J1q1CqRmfgYtvhwGyS";
  nidorina-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOWsvDgz+5XDuebTSNfVFPDIfABIIb4E90DpC11b1xjb";
  nidorina-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIj1DtHb164ql9QQyWm2e/XFR4BwIbwmBEBlt7PJLf6o";
  nidorino-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHqEtUz535gIQWxeh+8QXhmsMmZnzi9lvBqAyPdUpafF";
  nidorino-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICKmytmOBAvZtO3lYnjxmsyIOX8KH673QpXr1FJ55fg5";
  ninetales-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFVVyn+9AoVFYtE9sxXrX0Sx9HJEsf9a7KGbS0XQQH+p";
  ninetales-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPIK6A8IP3dtwdWdOhLjWGQdPKlXwpt7DT4EXVT1b6WK";
  poliwag-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDFYTge2v+R/LP5iGrnnHOwOqLHw8EvCylMfaCoV4qOq";
  poliwag-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIzfzdUBKCm6nNI5xnr/QRDTZ9A27PO3VHjXTDrQTj30";
  porygon-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMJdzB4BOG0OQ66z+W8LXMgvCZV5crIM2QXXui1uWAoF";
  porygon-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINje/cjSZFD5HeVzEnh9I+ZMAqFYTJ7I8qVJxIvNV0/r";
  slowpoke-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMLjS27rFTsc1DkJXyp7PIGOeCJeVaQaVUjGUmwfHs6P";
  slowpoke-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGaCUi9otulZfg9Qc58SEiaKkJNLf2K6ODpFly0Q37Xk";
  victreebel-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINHnszx7Jrq1wtW9wwmuk3ehWswgrn/dcRfIJM3QXxfG";
  victreebel-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMnMmBRZhce8ADtcG84UM2JgNoHXFi7zoR3BG51Oosvf";
  vileplume-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPHZRWZkhrTWFu4i9xDrtfSMInMkv+DUPhcyFB4msUe0";
  vileplume-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBiRkhb7YYU/R/Cq11jjLWE6UE7Aqo2rOIGLu5lXvao6";
  wigglytuff-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB84c9n+Bx6YlrL9Xyul+hnzWiFGiA1S/CwvhuHVq7Fd";
  wigglytuff-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHcX/8/ytI937OBL6HhQfY2DZEFvpHcMhc09et7H6xRz";
  zubat-primary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN2/9Gz4MEx3p2qN+fusdrx0p+3GfsF1J1NpRons5KqU";
  zubat-secondary-key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHjMEWk+dcjyiCfHAiudenDkHC2fvDWyTwMWpdfQ2Ie6";
}
