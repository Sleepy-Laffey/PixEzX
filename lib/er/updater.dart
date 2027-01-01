import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/er/lprinter.dart';

enum Result { yes, no, timeout }

class Updater {
  static Result result = Result.timeout;
  static String? latestVersion;

  static Future<Result> check() async {
    if (Constants.isGooglePlay) return Result.no;
    // 本地版本必须作为参数传进去：compute 起的新 isolate 里 Constants.tagName
    // 还是编译期字面量，拿不到 main() 里从 PackageInfo 写入的值
    final result = await compute(checkUpdate, Constants.tagName);
    Updater.result = result;
    return result;
  }
}

Future<Result> checkUpdate(String localVersion) async {
  LPrinter.d("check for update ============ local:$localVersion");
  try {
    Response response =
        await Dio(BaseOptions(baseUrl: 'https://api.github.com'))
            .get('/repos/${Constants.releaseRepo}/releases/latest');
    String tagName = response.data['tag_name'];
    Updater.latestVersion = tagName;
    LPrinter.d("tagName:$tagName ");
    if (tagName != localVersion) {
      List<String> remoteList = tagName.split(".");
      List<String> localList = localVersion.split(".");
      LPrinter.d("r:$remoteList l$localList");
      if (remoteList.length != localList.length) return Result.yes;
      for (var i = 0; i < remoteList.length; i++) {
        int r = int.tryParse(remoteList[i]) ?? 0;
        int l = int.tryParse(localList[i]) ?? 0;
        LPrinter.d("r:$r l$l");
        if (r > l) return Result.yes;
      }
    }
  } catch (e) {
    print(e);
    return Result.timeout;
  }
  return Result.no;
}
