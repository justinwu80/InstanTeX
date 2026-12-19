# Third-party components

- [TeXpresso](https://github.com/let-def/texpresso) provides the live TeX worker and page renderer. InstanTeX pins the upstream checkout in `Scripts/build-texpresso.sh` and applies the changes in `Scripts/texpresso-live.patch`. The upstream TeXpresso license is included with the built app.
- [SyncTeX](https://github.com/jlaurens/synctex) provides PDF-to-source mapping. Its parser, revision, and license are in `Vendor/SyncTeX`.
- [MuPDF](https://mupdf.com/releases) is linked by the TeXpresso renderer. The Homebrew build uses MuPDF’s open-source AGPL release. Its license is copied into the app when available.
- [Tectonic](https://github.com/tectonic-typesetting/tectonic) supplies a TeX engine and package provider when bundled. Its license is copied into the app when available. TeX package and font files are obtained separately from the user’s TeX distribution or Tectonic bundle.

The binary package includes native dependencies discovered at build time. Review the licenses and corresponding-source terms for the dependencies in the binary you plan to distribute.
