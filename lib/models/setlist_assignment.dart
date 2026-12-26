import 'package:json_annotation/json_annotation.dart';

part 'setlist_assignment.g.dart';

@JsonSerializable()
class SetlistAssignment {
  SetlistAssignment({
    required this.oderId,
    this.roleOverride,
    this.keyOverride,
    this.notes,
  });

  factory SetlistAssignment.fromJson(Map<String, dynamic> json) =>
      _$SetlistAssignmentFromJson(json);

  /// The user id. The name is a typing mistake that is part of the stored data
  /// (`assignments.<user id>.oderId`): a tool that reads setlists must ask for
  /// `oderId`. Rename it only with a reader that accepts both names, and keep
  /// writing this one for as long as older app versions are in use.
  @JsonKey(defaultValue: '')
  final String oderId;
  final String? roleOverride;
  final String? keyOverride;
  final String? notes;

  SetlistAssignment copyWith({
    String? oderId,
    String? roleOverride,
    String? keyOverride,
    String? notes,
    bool clearRoleOverride = false,
    bool clearKeyOverride = false,
    bool clearNotes = false,
  }) {
    return SetlistAssignment(
      oderId: oderId ?? this.oderId,
      roleOverride: clearRoleOverride
          ? null
          : (roleOverride ?? this.roleOverride),
      keyOverride: clearKeyOverride ? null : (keyOverride ?? this.keyOverride),
      notes: clearNotes ? null : (notes ?? this.notes),
    );
  }

  Map<String, dynamic> toJson() => _$SetlistAssignmentToJson(this);
}
