# Third-party notices

The [MIT license](LICENSE) covers Zavebar's own code. Third-party code retains its original terms.

## libwebp 1.6.0

Zavebar uses libwebp for animated WebP export. [Sources/CWebP](Sources/CWebP/) contains selected files from [webmproject/libwebp v1.6.0](https://github.com/webmproject/libwebp/tree/4fa21912338357f89e4fd51cf2368325b59e9bd9), including SharpYUV. [CWebP.h](Sources/CWebP/include/CWebP.h) is the local SwiftPM umbrella header.

- [Copyright, redistribution conditions and disclaimer](Sources/CWebP/COPYING)
- [Contributors](Sources/CWebP/AUTHORS)
- [Additional patent grant](Sources/CWebP/PATENTS)

The [build script](scripts/build.sh) copies these three documents to `Zavebar.app/Contents/Resources/libwebp/`. Keep them with redistributed builds.

## Translation providers

The project license does not grant access to third-party services. Review the [translation disclaimer](README.md#third-party-translation-disclaimer) and [privacy guide](PRIVACY.md) before enabling an online provider.
