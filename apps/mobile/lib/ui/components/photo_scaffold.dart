import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/photo_layout.dart';
import 'package:mila/ui/components/scaffold.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/palette.g.dart';

/// A black screen: welcome, reveal, mutual and date day. With a [photo] the
/// words lie over it, beside it or below it as the window allows.
class PhotoScaffold extends StatelessWidget {
  const new({
    required this.child,
    this.photo,
    this.header,
    this.footer,
    this.onBack,
    this.backLabel,
    this.notice,
    super.key,
  }) : assert(
         photo == null || (footer == null && onBack == null),
         'Over a photo, put actions in child and a back button in header',
       );

  final Widget child;

  /// Usually a `FullBleedPhoto` without its own shading.
  final Widget? photo;

  /// Over the top of the photo, such as the wordmark.
  final Widget? header;
  final Widget? footer;
  final VoidCallback? onBack;
  final String? backLabel;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final picture = photo;
    return Theme(
      data: photoTheme(),
      child: Builder(
        builder: (context) => picture == null
            ? MilaScaffold(
                onBack: onBack,
                backLabel: backLabel,
                trailing: header,
                footer: footer,
                notice: notice,
                body: child,
              )
            : AnnotatedRegion(
                value: milaOverlayStyle(MilaPalette.photo),
                child: Scaffold(
                  resizeToAvoidBottomInset: false,
                  body: AdaptivePhotoLayout(
                    media: picture,
                    header: header,
                    content: child,
                  ),
                ),
              ),
      ),
    );
  }
}
