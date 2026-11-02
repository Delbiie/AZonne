import '../../desktop/platform.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../../mobile/widgets/wide_sections.dart';
import '../../widgets/app_logo.dart';
import 'pro_about.dart';
import 'package:flixquest/widgets/app_version_builder.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    if (WideSections.isWide(context)) return _wide(context);
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(title: tr('about')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              gutter,
              AppSpace.lg,
              gutter,
              AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.card * 3),
                  child: const SizedBox.square(
                      dimension: 96, child: AppLogo(pro: false)),
                ),
              ),
              const SizedBox(height: AppSpace.lg),
              const _TitleLine(),
              const SizedBox(height: AppSpace.xs),
              const _VersionLine(),
              const SizedBox(height: AppSpace.xxl),
              const ProAboutSection(),
              const SizedBox(height: AppSpace.xxl),
              _aboutGroup(context),
              const SizedBox(height: AppSpace.xxl),
              if (!isDesktop) _followGroup(),
              const SizedBox(height: AppSpace.xxl),
              const _Footer(),
            ],
          ),
        ),
      ),
    );
  }

  /// PC: the logo block on top, the four groups in balanced columns with
  /// their names on the left.
  Widget _wide(BuildContext context) {
    final palette = AppPalette.of(context);
    final groups = <SettingsGroup>[
      ...ProAboutSection.groups(context),
      _aboutGroup(context),
      if (!isDesktop) _followGroup(),
    ];
    final icons = <IconData>[
      PhosphorIcons.sparkle(),
      PhosphorIcons.scales(),
      PhosphorIcons.info(),
      PhosphorIcons.shareNetwork(),
    ];
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(title: tr('about')),
      body: WideSections(
        key: const ValueKey<String>('about-wide'),
        sections: <WideSection>[
          for (var i = 0; i < groups.length; i++)
            WideSection.group(groups[i], icon: icons[i]),
        ],
        header: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.card * 2),
              child: const SizedBox.square(
                  dimension: 64, child: AppLogo(pro: false)),
            ),
            const SizedBox(width: AppSpace.lg),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _TitleLine(start: true),
                  SizedBox(height: AppSpace.xs),
                  _VersionLine(start: true),
                ],
              ),
            ),
            const _Footer(end: true),
          ],
        ),
      ),
    );
  }

  SettingsGroup _aboutGroup(BuildContext context) {
    final palette = AppPalette.of(context);
    return SettingsGroup(
      title: tr('about'),
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: Column(
            children: [
              Text(
                tr('endorsment'),
                textAlign: TextAlign.center,
                style: AppType.body.copyWith(color: palette.secondaryText),
              ),
              const SizedBox(height: AppSpace.md),
              // TMDB's logo is artwork and keeps its own colours.
              InkWell(
                borderRadius: BorderRadius.circular(AppRadii.card),
                onTap: () => _open('https://themoviedb.org'),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.md),
                  child: Image.asset(
                    'assets/images/tmdb_logo.png',
                    height: 36,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!isDesktop) ListRow(
          icon: PhosphorIcons.bug(),
          label: tr('report_issue'),
          showsNext: false,
          trailing: Icon(
            PhosphorIcons.arrowSquareOut(),
            size: 18,
            color: palette.mutedText,
          ),
          onTap: () => _open(
            'https://github.com/beamlakaschalew/cinemax/issues/new/choose',
          ),
        ),
      ],
    );
  }

  SettingsGroup _followGroup() => SettingsGroup(
        title: tr('follow_cinemax'),
        children: [
          _LinkRow(
            icon: PhosphorIcons.instagramLogo(),
            label: 'Instagram',
            uri: 'https://instagram.com/flixquestapp',
          ),
          _LinkRow(
            icon: PhosphorIcons.telegramLogo(),
            label: 'Telegram',
            uri: 'https://t.me/flixquestapp',
          ),
          _LinkRow(
            icon: PhosphorIcons.githubLogo(),
            label: 'GitHub',
            uri: 'https://github.com/beamlakaschalew/cinemax',
          ),
          _LinkRow(
            icon: PhosphorIcons.envelopeSimple(),
            label: 'flixquestapp@gmail.com',
            uri: 'mailto:flixquestapp@gmail.com',
          ),
        ],
      );
}

class _TitleLine extends StatelessWidget {
  const _TitleLine({this.start = false});
  final bool start;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisAlignment:
          start ? MainAxisAlignment.start : MainAxisAlignment.center,
      children: <Widget>[
        Flexible(
          child: Text(
            'AZonne',
            textAlign: TextAlign.center,
            style: AppType.scaled(context, AppType.pageTitle)
                .copyWith(color: palette.foreground),
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        const ProBadge(height: 24),
      ],
    );
  }
}

class _VersionLine extends StatelessWidget {
  const _VersionLine({this.start = false});
  final bool start;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return AppVersionBuilder(
      builder: (context, installed) {
        final version = installed ?? proVersion;
        return Text(
          tr('app_version', namedArgs: {'version': version}),
          textAlign: start ? TextAlign.start : TextAlign.center,
          style: AppType.metadata.copyWith(color: palette.mutedText),
        );
      },
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({this.end = false});
  final bool end;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final align = end ? TextAlign.end : TextAlign.center;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          end ? CrossAxisAlignment.end : CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          tr('made_with'),
          textAlign: align,
          style: AppType.cardTitle.copyWith(color: palette.foreground),
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          tr('year_range', namedArgs: {'startYear': '2018', 'endYear': '2026'}),
          textAlign: align,
          style: AppType.metadata.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: AppSpace.md),
        Text(
          proCopyright,
          textAlign: align,
          style: AppType.metadata.copyWith(color: palette.mutedText),
        ),
      ],
    );
  }
}

Future<void> _open(String uri) =>
    launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication);

/// A place to follow AZonne, which opens outside the app.
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.icon, required this.label, required this.uri});

  final IconData icon;
  final String label;
  final String uri;

  @override
  Widget build(BuildContext context) {
    return ListRow(
      icon: icon,
      label: label,
      showsNext: false,
      trailing: Icon(
        PhosphorIcons.arrowSquareOut(),
        size: 18,
        color: AppPalette.of(context).mutedText,
      ),
      onTap: () => _open(uri),
    );
  }
}
