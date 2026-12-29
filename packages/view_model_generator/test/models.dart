// Declarations that the generator tests import with a prefix.

class Repo {
  Repo(this.id);

  final String id;
}

typedef LoadRepo = Repo Function(String id);

class Loader {
  Loader({required this.load});

  final LoadRepo load;
}
