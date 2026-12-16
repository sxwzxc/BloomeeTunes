part of 'downloader_cubit.dart';

class DownloaderState extends Equatable {
  final List<Track> downloaded;

  const DownloaderState({this.downloaded = const []});

  @override
  List<Object> get props => [downloaded];
}
