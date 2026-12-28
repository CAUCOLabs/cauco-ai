# Third-Party Notices

CAUCO AI uses the following pinned Swift Package Manager dependencies. Their
copyright notices and license terms must remain available when the application
or its source is redistributed.

| Dependency | Pinned version | License | Required attribution / notice |
| --- | --- | --- | --- |
| [HighlightSwift](https://github.com/appstefan/HighlightSwift/tree/f2c436fff4c40e1e679c0658ab713e14c0ffa5e2) | 1.0.9 | MIT | Retain Stefan Britton's copyright and MIT notice. The bundled Highlight.js assets carry a separate BSD 3-Clause notice for Ivan Sagalaev. |
| [swift-cmark](https://github.com/swiftlang/swift-cmark/tree/08ddb528923cc1a6527e02b7a1aee9e516ca749a) | 0.9.0 | BSD 2-Clause | Retain John MacFarlane's copyright and BSD notice. The checkout also identifies Houdini-derived files; retain their source/binary notices when those files are redistributed. |
| [swift-markdown](https://github.com/swiftlang/swift-markdown/tree/25cb61d3482054b09ae76ca4f281b1bfe7fe5a43) | 0.9.0 | Apache License 2.0 | Retain the Apache license, copyright notices and `NOTICE.txt`. Its notice also identifies Swift Argument Parser (Apache 2.0) and a cmark-gfm derivation (BSD-2). |
| [ZIPFoundation](https://github.com/weichsel/ZIPFoundation/tree/e7048f0569f0ba37df26f8357f560b9d25e9a284) | 0.9.21 | MIT | Retain Thomas Zoechling's copyright and MIT notice. |

These obligations are attribution and license-notice obligations; they do not
require CAUCO AI's source to be relicensed under the dependency licenses.
Redistributions should include this notice together with the complete upstream
license texts from the pinned checkouts (MIT, BSD 2-Clause, BSD 3-Clause and
Apache 2.0, including the Swift Runtime Library Exception where applicable).

The license files verified at the pinned revisions are:

- HighlightSwift `LICENSE.md` and `Sources/HighlightSwift/HighlightJS/LICENSE.md`
- swift-cmark `COPYING`
- swift-markdown `LICENSE.txt` and `NOTICE.txt`
- ZIPFoundation `LICENSE`
