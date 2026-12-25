{
  description = "homelab-core NixOS LXC hosts (admin, ai, postgres, cloudflared, garage, vaultwarden, ci, hub, knot)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # keeps its own nixpkgs, the knot is built and tested against that one
    tangled.url = "git+https://tangled.org/did:plc:j5hmlfdrwkvtxm7cjmu7j2is";
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, sops-nix, rex, tangled }:
    let
      system = "x86_64-linux";
      # Fresher packages (the AI CLIs) for hosts that opt in via `unstable`.
      unstable = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
      };
      mkHost = modules: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit unstable; };
        inherit modules;
      };
    in
    {
      nixosConfigurations = {
        # on-demand shells
        admin      = mkHost [ ./nix/hosts/admin.nix ];
        ai         = mkHost [ ./nix/hosts/ai.nix ];

        # always-on services (secrets via sops-nix)
        postgres    = mkHost [ ./nix/hosts/postgres.nix sops-nix.nixosModules.sops ];
        cloudflared = mkHost [ ./nix/hosts/cloudflared.nix sops-nix.nixosModules.sops ];
        garage      = mkHost [ ./nix/hosts/garage.nix sops-nix.nixosModules.sops ];
        vaultwarden = mkHost [ ./nix/hosts/vaultwarden.nix sops-nix.nixosModules.sops ];
        ci          = mkHost [ ./nix/hosts/ci.nix sops-nix.nixosModules.sops ];

        # always-on, no secrets from the repo
        hub         = mkHost [ ./nix/hosts/hub.nix rex.nixosModules.default ];
        knot        = mkHost [ ./nix/hosts/knot.nix tangled.nixosModules.knot-rs ];
      };
    };
}
