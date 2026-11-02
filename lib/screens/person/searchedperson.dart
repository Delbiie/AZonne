import 'package:flutter/material.dart';

import '/models/person.dart';
import '/widgets/person_widgets.dart';

class SearchedPersonDetailPage extends StatefulWidget {
  final Person? person;
  final String heroId;

  const SearchedPersonDetailPage({
    super.key,
    this.person,
    required this.heroId,
  });

  @override
  SearchedPersonDetailPageState createState() =>
      SearchedPersonDetailPageState();
}

class SearchedPersonDetailPageState extends State<SearchedPersonDetailPage>
    with AutomaticKeepAliveClientMixin<SearchedPersonDetailPage> {
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PersonDetailView(
      personId: widget.person!.id!,
      name: widget.person!.name ?? '',
      subtitle: widget.person!.department,
      profilePath: widget.person!.profilePath,
      heroId: widget.heroId,
      isPersonAdult: widget.person!.adult,
    );
  }

  @override
  bool get wantKeepAlive => true;
}
