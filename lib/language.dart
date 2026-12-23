import 'package:nhnk/platform_support.dart';
import 'dart:async';
import 'dart:convert' as conv;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:nhnk/storage.dart';
import 'API/api_coms.dart';
import 'Popups/popups.dart';
import 'Pages/startup_page.dart';
import 'l10n/strings.g.dart';
export 'l10n/strings.g.dart' show LanguagePack;
class AppStrings{
  static bool _hasInit = false;
  static late final String _defaultLocale;

  static List<String> _supportedLanguages = ['hu', 'en'];
  static List<String> _supportedLanguagesFlags = ['🇭🇺', '🇺🇸/🇬🇧'];
  static final Map<String, LanguagePack> _languages = {};

  static List<String> _downloadedSupportedLanguages = [];
  static List<String> _downloadedSupportedLanguagesFlags = [];
  static final Map<String, LanguagePack> _downloadedLanguages = {};

  static void initialize(){
    if(_hasInit){
      refreshMaterialLocale();
      return;
    }
    _defaultLocale = AppPlatform.localeName.split('_')[0].toLowerCase();
    // The built-in text comes from lib/l10n/app_hu.arb and app_en.arb.
    _languages.addAll({
      _supportedLanguages[0]: const LanguagePack(builtInHu),
      _supportedLanguages[1]: const LanguagePack(builtInEn),
    });
    _hasInit = true;
    refreshMaterialLocale();
  }

  static String popupLangPrev_Header = "ERROR";
  static String popupLangPrev_Description = "ERROR";
  static String popupLangPrev_Button = "ERROR";
  static String popupLangPrev_ObtainingLang = "ERROR";
  static String popupLangPrev_ObtainingLangError = "ERROR";

  static void setupPopupPreviews(LanguagePack pack){
    popupLangPrev_Header = pack.popup_case8_AcceptLanguageSuggestion;
    popupLangPrev_Description = pack.popup_case8_AcceptLanguageSuggestionDescription;
    popupLangPrev_Button = pack.popup_case8_ButtonAcceptLang;
    popupLangPrev_ObtainingLang = pack.popup_case1_langSwap_DownloadingLang;
    popupLangPrev_ObtainingLangError = pack.popup_case1_langSwap_DownloadingLangFail;
  }

  static LanguagePack getLanguagePack(){
    return _getLangPack(_getCurrentLang());
  }

  static String _getCurrentLang(){
    final currLangId = DataCache.getUserSelectedLanguage();
    final selectonList = _supportedLanguages + _downloadedSupportedLanguages;
    if(currLangId == null || currLangId == -1 || currLangId >= selectonList.length){
      return _defaultLocale;
    }
    return selectonList[currLangId];
  }

  static String getCurrentLangCode() => _getCurrentLang();

  /// The locale handed to MaterialApp, so Flutter's own widgets (date and time
  /// pickers, OK/Cancel, tooltips, text selection) speak the app's language
  /// instead of always English. Languages Flutter has no translations for fall
  /// back to English.
  static final ValueNotifier<Locale> materialLocale = ValueNotifier(const Locale('en'));

  static Locale resolveMaterialLocale(String code) {
    final lang = code.toLowerCase();
    return kMaterialSupportedLanguages.contains(lang) ? Locale(lang) : const Locale('en');
  }

  /// Call after the selected language changes.
  static void refreshMaterialLocale() {
    materialLocale.value = resolveMaterialLocale(_getCurrentLang());
  }

  static LanguagePack _getLangPack(String id){
    final selectonList = _languages;
    selectonList.addAll(_downloadedLanguages);
    if(!selectonList.containsKey(id)){
      return _languages[_supportedLanguages[1]]!; // default to english, if user device lang is not supported
    }
    return selectonList[id]!;
  }

  static String getStringWithParams(String base, List<dynamic> params){
    String result = "" + base;
    for(int i = 0; i < params.length; i++){
      result = result.replaceAll('%$i', '${params[i].toString()}');
    }
    // The English templates are written for many; Hungarian needs no plural.
    return result.replaceAllMapped(
        RegExp(r'\b1 (day|unread message)s\b'), (m) => '1 ${m[1]}');
  }

  static String getStringPrural(String one, String multiple, int determiner){
    return determiner <= 0 ? one : multiple;
  }

  static List<String> getAllLangFlags(){
    return _supportedLanguagesFlags + _downloadedSupportedLanguagesFlags;
  }

  static List<String> getAllLangCodes(){
    return _supportedLanguages + _downloadedSupportedLanguages;
  }

  static List<String> getAllDownloadedCodes(){
    return _downloadedSupportedLanguages;
  }

  static List<String> getLanguageNamesWithFlag(){
    final List<String> list = [];
    final List<LangPackMap> langNames = Language.getAllLanguagesWithNative();
    final obtainedList = _supportedLanguages + _downloadedSupportedLanguages;
    for(var item in obtainedList){
      for(var item2 in langNames){
        if(item2.langId == item){
          list.add("${item2.langFlag} ${item2.langName}");
          break;
        }
      }
    }
    for(var item in langNames){
      if(obtainedList.contains(item.langId)){
        continue;
      }
      list.add("${item.langFlag} ${item.langName}");
    }
    return list;
  }

  static bool hasLanguageDownloaded(String id){
    final list = _supportedLanguages + _downloadedSupportedLanguages;
    return list.contains(id);
  }

  static void saveDownloadedLanguageData(){
    DataCache.setDownloadedSupportedLanguages(_downloadedSupportedLanguages);
    final List<String> converted = [];
    for(var item in _downloadedLanguages.values){
      converted.add(LanguagePacks.toJson(item));
    }
    DataCache.setDownloadedSupportedLanguagesData(converted);
  }

  static Timer _loadDownloadLangTimer = Timer(Duration.zero, () {});

  static Future<void> loadDownloadedLanguageData(BuildContext context)async{
    final downloadedSupportedLanguages = DataCache.getDownloadedSupportedLanguages();

    // The downloadable packs were retired: most were only part translated, so picking
    // one left the app in a mix of two languages. Anything still stored from before is
    // dropped, and a user sitting on one of them goes back to their device language.
    if(downloadedSupportedLanguages.isNotEmpty){
      await DataCache.setDownloadedSupportedLanguages(<String>[]);
      await DataCache.setDownloadedSupportedLanguagesData(<String>[]);
      _downloadedSupportedLanguages = [];
      _downloadedSupportedLanguagesFlags = [];
      _downloadedLanguages.clear();

      final selected = DataCache.getUserSelectedLanguage();
      if(selected != null && selected >= _supportedLanguages.length){
        await DataCache.setUserSelectedLanguage(-1);
      }
      return;
    }

    final List<String> converted = DataCache.getDownloadedSupportedLanguagesData();
    for(int i = 0; i < downloadedSupportedLanguages.length; i++){
      LanguagePacks.fromJson(downloadedSupportedLanguages[i], converted[i], ()async{
        if(!DataCache.getHasNetwork()){
          return;
        }
        await Language.getLanguagePackById(await Language.getAllLanguages(), downloadedSupportedLanguages[i]);
        _loadDownloadLangTimer.cancel();
        _loadDownloadLangTimer = Timer(const Duration(seconds: 3), (){
          saveDownloadedLanguageData();
          Navigator.popUntil(context, (route) => route.willHandlePopInternally);
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const Splitter()),
          );
        });
      });
    }
  }
}

/// Downloaded language packs: JSON with the same keys as the ARB files.
class LanguagePacks{
  /// Registers a downloaded pack. A pack that lacks a key the app needs is
  /// reported through [onLanguageOutdated] so it can be fetched again; keys
  /// marked optional fall back to English instead.
  static LanguagePack fromJson(String countryId, String json, VoidCallback onLanguageOutdated){
    if(AppStrings._downloadedSupportedLanguages.contains(countryId)){
      // overwrite
      final duplicateIdx = AppStrings._downloadedSupportedLanguages.indexOf(countryId);
      AppStrings._downloadedSupportedLanguages.removeAt(duplicateIdx);
      AppStrings._downloadedSupportedLanguagesFlags.removeAt(duplicateIdx);
      AppStrings._downloadedLanguages.remove(countryId);
    }
    final LanguagePack decodedLangPack;
    try{
      final decoded = conv.json.decode(json);
      if(decoded is! Map) throw const FormatException('not an object');
      final values = <String, String>{
        for(final e in decoded.entries)
          if(e.key is String && e.value is String) e.key as String: e.value as String,
      };
      final missing = allKeys.where((k) => !values.containsKey(k) && !optionalKeys.contains(k));
      if(missing.isNotEmpty) throw FormatException('missing ${missing.length} keys');
      decodedLangPack = LanguagePack(values);
    }
    catch(error){
      Future.delayed(Duration.zero,(){
        onLanguageOutdated();
      });
      return AppStrings.getLanguagePack(); // language invalid
    }
    // add to db
    AppStrings._downloadedSupportedLanguagesFlags.add(decodedLangPack.language_flag);
    AppStrings._downloadedSupportedLanguages.add(countryId);
    AppStrings._downloadedLanguages.addAll({countryId:decodedLangPack});

    return decodedLangPack;
  }

  static String toJson(LanguagePack lang) => conv.json.encode(lang.values);
}

class LanguageManager{
  static Future<void> suggestLang(BuildContext context, VoidCallback? blur, VoidCallback? closeBlur)async{
    final cacheTime = await getInt('SuggestLangUpdateCacheTime') ?? -1;
    final nudgeAmount = await getInt('SuggestLangNudgeTime') ?? 0;
    if((DateTime.now().millisecondsSinceEpoch - cacheTime) < const Duration(hours: 24).inMilliseconds ||
      nudgeAmount >= 3){
      return;
    }
    final supportedUserLang = await Language.checkSupportedUserLanguage();
    final preferedLang = DataCache.getUserSelectedLanguage()!;
    if(!supportedUserLang || preferedLang != -1 || !DataCache.getHasNetwork()){
      // applied via native, or has a language preference, or no network
      return;
    }
    final deviceLang = AppPlatform.localeName.split('_')[0].toLowerCase();
    // Downloadable packs are retired and dropped on the next start, so only a
    // shipped language can be offered.
    if(!AppStrings._supportedLanguages.contains(deviceLang)){
      return;
    }
    var langPack = await Language.getLanguagePackById(await Language.getAllLanguages(), deviceLang);
    if(langPack == null){
      return;
    }
    //AppHaptics.attentionImpact();
    AppStrings.saveDownloadedLanguageData();
    AppStrings.setupPopupPreviews(langPack);
    await saveInt('SuggestLangUpdateCacheTime', DateTime.now().millisecondsSinceEpoch);
    await saveInt('SuggestLangNudgeTime', nudgeAmount + 1);
    if (!context.mounted || !await showLanguageSuggestionPopup(context)) return;
    final idx = AppStrings.getAllLangCodes().indexOf(deviceLang);
    await DataCache.setUserSelectedLanguage(idx);
    AppStrings.initialize();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const Splitter()), (route) => false);
  }

  static Future<void> refreshAllDownloadedLangs()async{
    final cacheTime = await getInt('RefreshLangCacheTime') ?? -1;
    if((DateTime.now().millisecondsSinceEpoch - cacheTime) < const Duration(hours: 24).inMilliseconds || !DataCache.getHasNetwork()){
      // not enough time passed, or no network
      return;
    }
    final downloadedLangs = AppStrings.getAllDownloadedCodes();
    await saveInt('RefreshLangCacheTime', DateTime.now().millisecondsSinceEpoch);
    if(downloadedLangs.isEmpty){
      return;
    }
    final allLangs = await Language.getAllLanguages();
    for(var item in downloadedLangs){
      await Language.getLanguagePackById(allLangs, item);
    }
    AppStrings.saveDownloadedLanguageData();
    // once the app is reloaded, changes will be seen, but no need to make it instant, as nothing is missing
  }
}