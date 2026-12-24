{pkgs, ...}: {
  home.packages = [
    pkgs.ffmpegthumbnailer
    pkgs.kdePackages.okular
    pkgs.mpv
    pkgs.pcmanfm
    pkgs.poppler-utils
    pkgs.tumbler
    pkgs.viewnior
    pkgs.xarchiver
  ];

  # PCManFM defaults to useful previews and a compact, keyboard-friendly
  # layout. Thumbnail generation is provided by Tumbler, Poppler and FFmpeg.
  xdg.configFile."pcmanfm/default/pcmanfm.conf".text = ''
    [config]
    bm_open_method=0

    [volume]
    mount_on_startup=1
    mount_removable=1
    autorun=1

    [ui]
    always_show_tabs=0
    close_on_unmount=1
    side_pane_mode=places
    view_mode=list
    show_hidden=1
    show_thumbnail=1
    thumbnail_max=2048
    big_icon_size=64
    small_icon_size=24
    side_pane_icon_size=24
    sort=name;ascending;
    toolbar=newtab;navigation;home;
    show_statusbar=1
    pathbar_mode_buttons=1
  '';

  xdg = {
    desktopEntries.nvim-pdf = {
      name = "PDF Reader (Neovim)";
      genericName = "PDF Viewer";
      comment = "Read PDFs inside Neovim with pdfreader.nvim";
      exec = "${pkgs.kitty}/bin/kitty --class nvim-pdf nvim %f";
      icon = "application-pdf";
      terminal = false;
      categories = ["Office" "Viewer"];
      mimeType = ["application/pdf"];
    };

    mimeApps = {
      enable = true;
      defaultApplications = {
        "x-scheme-handler/http" = ["librewolf.desktop"];
        "x-scheme-handler/https" = ["librewolf.desktop"];
        "text/html" = ["librewolf.desktop"];
        "application/xhtml+xml" = ["librewolf.desktop"];

        "inode/directory" = ["pcmanfm.desktop"];
        "application/pdf" = ["okularApplication_pdf.desktop" "nvim-pdf.desktop"];

        "image/bmp" = ["viewnior.desktop"];
        "image/gif" = ["viewnior.desktop"];
        "image/jpeg" = ["viewnior.desktop"];
        "image/png" = ["viewnior.desktop"];
        "image/svg+xml" = ["viewnior.desktop"];
        "image/tiff" = ["viewnior.desktop"];
        "image/webp" = ["viewnior.desktop"];

        "video/mp4" = ["mpv.desktop"];
        "video/webm" = ["mpv.desktop"];
        "video/x-matroska" = ["mpv.desktop"];

        "application/gzip" = ["xarchiver.desktop"];
        "application/vnd.rar" = ["xarchiver.desktop"];
        "application/x-7z-compressed" = ["xarchiver.desktop"];
        "application/x-bzip2" = ["xarchiver.desktop"];
        "application/x-rar" = ["xarchiver.desktop"];
        "application/x-tar" = ["xarchiver.desktop"];
        "application/zip" = ["xarchiver.desktop"];

        # Office documents (home/desktop/libreoffice.nix). The nixpkgs
        # libreoffice wrapper ships unprefixed desktop entry IDs.
        "application/vnd.oasis.opendocument.text" = ["writer.desktop"];
        "application/vnd.oasis.opendocument.spreadsheet" = ["calc.desktop"];
        "application/vnd.oasis.opendocument.presentation" = ["impress.desktop"];
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document" = ["writer.desktop"];
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" = ["calc.desktop"];
        "application/vnd.openxmlformats-officedocument.presentationml.presentation" = ["impress.desktop"];
        "application/msword" = ["writer.desktop"];
        "application/vnd.ms-excel" = ["calc.desktop"];
        "application/vnd.ms-powerpoint" = ["impress.desktop"];
      };
    };
  };
}
