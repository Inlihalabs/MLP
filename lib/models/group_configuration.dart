import 'system_group.dart';

class GroupConfiguration {
  final SystemGroup group;
  final bool enabled;

  const GroupConfiguration({required this.group, required this.enabled});

  GroupConfiguration copyWith({bool? enabled}) {
    return GroupConfiguration(group: group, enabled: enabled ?? this.enabled);
  }
}
