import 'package:flutter/material.dart';
import 'package:openreads/l10n/app_localizations.dart';

/// A text folded to [foldedLines] with "Show more"/"Show less", for long
/// blurbs from the DNB or Google Books (FR-07-06). A text that fits shows in
/// full without the button.
class FoldingText extends StatefulWidget {
  final String text;
  final int foldedLines;

  const FoldingText(this.text, {super.key, this.foldedLines = 6});

  @override
  State<FoldingText> createState() => _FoldingTextState();
}

class _FoldingTextState extends State<FoldingText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final style = DefaultTextStyle.of(context).style;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: widget.foldedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        final folded = overflows && !_expanded;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              alignment: Alignment.topCenter,
              child: Text(
                widget.text,
                maxLines: folded ? widget.foldedLines : null,
                overflow: folded ? TextOverflow.fade : null,
              ),
            ),
            if (overflows)
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? l10n.showLess : l10n.showMore),
              ),
          ],
        );
      },
    );
  }
}
