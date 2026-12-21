/// A row or file an importer could not use, kept as a code plus the raw value
/// so the page can translate it and still show what was wrong.
class ImportIssue {
  const ImportIssue({required this.code, this.row = 0, this.value = ''});

  final String code;
  final int row;
  final String value;
}
