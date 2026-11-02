import 'package:flutter/material.dart';

import '/models/credits.dart';
import '/widgets/person_widgets.dart';

class CrewDetailPage extends StatefulWidget {
  final String heroId;
  final Crew? crew;

  const CrewDetailPage({
    super.key,
    this.crew,
    required this.heroId,
  });

  @override
  CrewDetailPageState createState() => CrewDetailPageState();
}

class CrewDetailPageState extends State<CrewDetailPage>
    with AutomaticKeepAliveClientMixin<CrewDetailPage> {
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PersonDetailView(
      personId: widget.crew!.id!,
      name: widget.crew!.name ?? '',
      subtitle: widget.crew!.job?.isNotEmpty == true
          ? widget.crew!.job
          : widget.crew!.department,
      profilePath: widget.crew!.profilePath,
      heroId: widget.heroId,
      isPersonAdult: widget.crew!.adult,
    );
  }

  @override
  bool get wantKeepAlive => true;
}
