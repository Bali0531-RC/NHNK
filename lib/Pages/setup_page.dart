import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:typed_data' show Uint8List;
import 'dart:math';
import 'dart:ui';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:nhnk/API/diag_log.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:nhnk/API/ics_calendar.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/haptics.dart';
import 'package:nhnk/local_file_actions.dart';
import 'package:nhnk/language.dart';
import '../API/api_coms.dart' as api;
import '../Misc/custom_snackbar.dart';
import '../biometric_lock.dart';
import '../storage.dart' as storage;
import '../storage.dart';
import 'main_page.dart' as main_page;
import 'onboarding/onboarding_shell.dart';
import 'onboarding/onboarding_steps.dart' as onboarding;
import '../Misc/text_search.dart';
import '../Misc/popup.dart';

class SetupPageInstituteSelection extends StatefulWidget{
  const SetupPageInstituteSelection({super.key, required this.fetchData, required this.callback});
  final bool fetchData;
  final Function(bool) callback;

  @override
  State<StatefulWidget> createState() => _SetupPageInstituteSelectionState();
}
class _SetupPageInstituteSelectionState extends State<SetupPageInstituteSelection>{

  void proceedToLogin(){
    if(!_canProceed){
      return;
    }

    PageDTO.validatedURL = false;
    PageDTO.selected = _selectedValue;

    Navigator.push(context, MaterialPageRoute(builder: (context) => const SetupPageLogin()));
  }

  int _hasData = 0;
  bool _drawNoInternet = false;

  final List<String> _filteredValues = [];
  late List<api.Institute> _institutes = [];
  String _selectedValue = AppStrings.getLanguagePack().instituteSelection_setupPage_LoadingText;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    fetchDataFromStorage();

    if(storage.DataCache.getHasNetwork()){
      _hasData++;
    }

    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      setState(() {

      });
    });

    FlutterNativeSplash.remove();

    Future.delayed(Duration.zero,()async{
      final results = await Connectivity().checkConnectivity();
      final hasNoNetwork = results.isEmpty || results.every((r) => r == ConnectivityResult.none);
      if (!mounted) return;
      setState(() {
        _drawNoInternet = hasNoNetwork;
      });
    });

    if(widget.fetchData) {
      if(!storage.DataCache.getHasNetwork()){
        return;
      }
      api.InstitutesRequest.fetchInstitutesJSON().then((value) {
        if(value == null){
          return;
        }
        setState(() {
          final data = api.InstitutesRequest.getDataFromInstitutesJSON(value);
          PageDTO.institutes = data;
          _institutes = data;

          for(var item in data){
            _filteredValues.add(item.Name);
          }

          _selectedValue = _filteredValues[Random().nextInt(1000) % _filteredValues.length];
          _hasData++;
        });

        widget.callback(false);
      });
    }
    else{
      setState(() {
        _drawNoInternet = false;
        _institutes = PageDTO.institutes!;

        for(var item in _institutes){
          _filteredValues.add(item.Name);
        }

        _selectedValue = _filteredValues[Random().nextInt(_filteredValues.length)];

        _hasData++;
      });
    }
  }
  
  Future<void> fetchDataFromStorage() async {
    PageDTO.username = storage.DataCache.getUsername() ?? "";
    PageDTO.password = await storage.DataCache.getPassword() ?? "";
  }

  String _snackbarMessage = "";
  Duration _displayDuration = Duration.zero;
  bool _shouldShowSnackbar = false;

  void _showSnackbar(String text, int displayDurationSec){
    if(!mounted){
      return;
    }
    setState(() {
      _shouldShowSnackbar = true;
      _displayDuration = Duration(seconds: displayDurationSec);
      _snackbarMessage = text;
    });
  }
  
  double _horizontalDrag = 0;
  bool _dragDebounce = false;
  bool _canProceed = true;

  final GlobalKey _dropdownSelectionGK = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return (_hasData < 2) ? Scaffold(
      body: GestureDetector(
        onHorizontalDragStart: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragEnd: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragUpdate: (e){
          _horizontalDrag += e.delta.dx;
          if(_horizontalDrag >= 25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            AppHaptics.lightImpact();
            Navigator.pop(context);
          }
        },
        child: Container(
          margin: const EdgeInsets.all(20),
          child: Center(
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: _drawNoInternet ?
              Text(
                AppStrings.getLanguagePack().instituteSelection_setupPage_NoNetwork,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.getTheme().textColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 38
                ),
              ) :
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.max,
                children: [
                  Text(
                    AppStrings.getLanguagePack().instituteSelection_setupPage_LoadingText,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: AppColors.getTheme().textColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 24
                    ),
                  ),
                  const SizedBox(height: 50),
                  CircularProgressIndicator(color: AppColors.getTheme().textColor),
                  const SizedBox(height: 20),
                  Text(
                    api.Generic.randomLoadingComment(storage.DataCache.getNeedFamilyFriendlyComments()!),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: AppColors.getTheme().textColor.withValues(alpha: .2),
                        fontWeight: FontWeight.w300,
                        fontSize: 10
                    ),
                  )
                ],
              ),
            ),
          ),
        ),
      ),
    ) : Scaffold(
        body: GestureDetector(
          onHorizontalDragStart: (_){
            _horizontalDrag = 0;
            _dragDebounce = false;
          },
          onHorizontalDragEnd: (_){
            _horizontalDrag = 0;
            _dragDebounce = false;
          },
          onHorizontalDragUpdate: (e){
            _horizontalDrag += e.delta.dx;
            if(_horizontalDrag <= -25 && !_dragDebounce){
              _horizontalDrag = 0;
              _dragDebounce = true;

              if(!_canProceed){
                _showSnackbar(AppStrings.getLanguagePack().instituteSelection_setupPage_SelectValidInstitute, 5);
                AppHaptics.attentionLightImpact();
                return;
              }

              AppHaptics.lightImpact();
              proceedToLogin();
            }
            else if(_horizontalDrag >= 25 && !_dragDebounce){
              _horizontalDrag = 0;
              _dragDebounce = true;

              AppHaptics.lightImpact();
              Navigator.pop(context);
            }
          },
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Center(
                child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.max,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 40),
                      Text(
                        AppStrings.getLanguagePack().instituteSelection_setupPage_SelectInstitute,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: AppColors.getTheme().textColor
                        ),
                      ),
                      const SizedBox(height: 60),
                      Column(
                        mainAxisSize: MainAxisSize.max,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: TextField(
                              keyboardType: TextInputType.name,
                              decoration: InputDecoration(
                                  contentPadding: const EdgeInsets.all(18),
                                  suffixIcon: Icon(Icons.search_rounded),
                                  labelText: AppStrings.getLanguagePack().instituteSelection_setupPage_Search,
                                  labelStyle: TextStyle(
                                      fontSize: 14,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                      fontWeight: FontWeight.w400
                                  ),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.all(Radius.circular(AppRadius.medium)),
                                      borderSide: BorderSide.none
                                  ),
                                  filled: true,
                                  fillColor: AppColors.getTheme().textColor.withValues(alpha: .05)
                              ),
                              style: TextStyle(
                                  fontSize: 16,
                                  color: AppColors.getTheme().textColor,
                                  fontWeight: FontWeight.w600
                              ),
                              autofocus: true,
                              enableSuggestions: false,
                              autocorrect: false,
                              onChanged: (value) {
                                AppHaptics.textEditingImpact();
                                setState(() {
                                  _filteredValues.clear();
                                  for(var item in _institutes){
                                    if(TextSearch.matches(item.Name, value)){
                                      _filteredValues.add(item.Name);
                                    }
                                  }
                                  if(_filteredValues.isNotEmpty) {
                                    _selectedValue = _filteredValues[0];
                                    _canProceed = true;
                                  } else{
                                    AppHaptics.attentionLightImpact();
                                    _filteredValues.add(AppStrings.getLanguagePack().instituteSelection_setupPage_SearchNotFound);
                                    _selectedValue = _filteredValues[0];
                                    _canProceed = false;
                                  }
                                });
                              },
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(8),
                            child: DropdownButtonFormField<String>(
                              key: _dropdownSelectionGK,
                              borderRadius: BorderRadius.circular(AppRadius.medium),
                              initialValue: _selectedValue, // The currently selected value.
                              icon: const SizedBox(),
                              style: TextStyle(
                                  color: AppColors.getTheme().textColor,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600
                              ),
                              enableFeedback: true,
                              onTap: AppHaptics.lightImpact,
                              focusColor: Colors.transparent,
                              dropdownColor: AppColors.getTheme().rootBackground,
                              decoration: InputDecoration(
                                  contentPadding: const EdgeInsets.all(18),
                                  suffixIcon: const Icon(Icons.arrow_drop_down_rounded),
                                  labelStyle: TextStyle(
                                      fontSize: 14,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                      fontWeight: FontWeight.w400
                                  ),
                                  border: const OutlineInputBorder(
                                      borderRadius: BorderRadius.all(Radius.circular(AppRadius.medium)),
                                      borderSide: BorderSide.none
                                  ),
                                  filled: true,
                                  fillColor: AppColors.getTheme().textColor.withValues(alpha: .05)
                              ),
                              items: _filteredValues.map<DropdownMenuItem<String>>((String value) {
                                return DropdownMenuItem<String>(
                                    value: value,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                                      child: Text(
                                        value,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.start,
                                        style: TextStyle(
                                          color: AppColors.getTheme().textColor,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w400
                                        ),
                                      ),
                                    )
                                );
                              }).toList(),
                              selectedItemBuilder: (context){
                                return _filteredValues.map<Widget>((String value){
                                  return Container(
                                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width - 105),
                                    child: Text(
                                      value,
                                      textAlign: TextAlign.start,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: TextStyle(
                                        color: AppColors.getTheme().textColor,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w400
                                      ),
                                    ),
                                  );
                                }).toList();
                              },
                              onChanged: (String? value) {
                                AppHaptics.lightImpact();
                                setState(() {
                                  _selectedValue = value!;
                                });
                              }
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 35),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Container(
                              margin: const EdgeInsets.all(15),
                              child: Text(
                                AppStrings.getLanguagePack().instituteSelection_setupPage_InstituteCantFindHelpText,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.getTheme().textColor.withValues(alpha: .6)
                                ),
                              ),
                            ),
                          ),
                          Container(
                            margin: const EdgeInsets.all(15),
                            decoration: BoxDecoration(
                                borderRadius: const BorderRadius.all(Radius.circular(AppRadius.pill)),
                                color: AppColors.getTheme().textColor.withValues(alpha: .06)
                            ),
                            child: IconButton(
                              onPressed: (){
                                _showSnackbar(AppStrings.getLanguagePack().instituteSelection_setupPage_InstituteCantFindHelpTextDescription, 12);
                                AppHaptics.attentionLightImpact();
                              },
                              icon: Icon(
                                Icons.question_mark_rounded,
                                color: AppColors.getTheme().textColor.withValues(alpha: .4),
                              ),
                              enableFeedback: true,
                              iconSize: 24,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 50),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: Row(
                          mainAxisSize: MainAxisSize.max,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ElevatedButton(
                                onPressed: (){
                                  AppHaptics.lightImpact();
                                  Navigator.pop(context);
                                },
                                style: ButtonStyle(
                                    backgroundColor: WidgetStateProperty.all(AppColors.getTheme().buttonEnabled),
                                    padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.arrow_back_ios_rounded,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    ),
                                    Text(
                                      AppStrings.getLanguagePack().any_setupPage_GoBack,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w400,
                                        fontSize: 12,
                                        color: AppColors.getTheme().textColor
                                      ),
                                    )
                                  ],
                                )
                            ),
                            SizedBox(width: MediaQuery.of(context).size.width / 10),
                            ElevatedButton(
                                onPressed: _canProceed ? (){
                                  AppHaptics.lightImpact();
                                  proceedToLogin();
                                } : (){
                                  _showSnackbar(AppStrings.getLanguagePack().instituteSelection_setupPage_SelectValidInstitute, 5);
                                  AppHaptics.attentionLightImpact();
                                },
                                style: ButtonStyle(
                                    backgroundColor: _canProceed ? WidgetStateProperty.all(AppColors.getTheme().buttonEnabled) : WidgetStateProperty.all(AppColors.getTheme().buttonDisabled),
                                    padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      AppStrings.getLanguagePack().any_setupPage_ProceedLogin,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w400,
                                          fontSize: 12,
                                          color: AppColors.getTheme().textColor
                                      ),
                                    ),
                                    Icon(
                                      Icons.arrow_forward_ios_rounded,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    ),
                                  ],
                                )
                            )
                          ],
                        ),
                      )
                    ],
                  ),
                ),
              ),
            ),
            Visibility(
              visible: _shouldShowSnackbar,
              child: AppSnackbar(text: _snackbarMessage, displayDuration: _displayDuration, /*dragAmmount: _snackbarDelta,*/ changer: (){
                if(!mounted){
                  return;
                }
                AppSnackbar.cancelTimer();
                setState(() {
                  _shouldShowSnackbar = false;
                });
              }, state: _shouldShowSnackbar,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SetupPageURLInput extends StatefulWidget{
  const SetupPageURLInput({super.key});
  @override
  State<StatefulWidget> createState() => _SetupPageURLInputState();
}
class _SetupPageURLInputState extends State<SetupPageURLInput>{

  bool _canProceed = false;

  void proceedToLogin(){
    if(!_canProceed){
      return;
    }

    PageDTO.customURL = PageDTO.normalizeCustomNeptunUrl(_rawNeptunURL);

    Navigator.push(context, MaterialPageRoute(builder: (context) => const SetupPageLogin()));
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      setState(() {

      });
    });

    FlutterNativeSplash.remove();
  }

  String _snackbarMessage = "";
  Duration _displayDuration = Duration.zero;
  bool _shouldShowSnackbar = false;

  void _showSnackbar(String text, int displayDurationSec){
    if(!mounted){
      return;
    }
    setState(() {
      _shouldShowSnackbar = true;
      _displayDuration = Duration(seconds: displayDurationSec);
      _snackbarMessage = text;
    });
  }

  double _horizontalDrag = 0;
  bool _dragDebounce = false;
  String _rawNeptunURL = "";
  Timer? _warnTimer;

  @override
  void dispose() {
    _warnTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GestureDetector(
        onHorizontalDragStart: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragEnd: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragUpdate: (e){
          _horizontalDrag += e.delta.dx;
          if(_horizontalDrag <= -25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            if(!_canProceed){
              _showSnackbar(AppStrings.getLanguagePack().urlLogin_setupPage_InvalidUrl, 5);
              AppHaptics.attentionLightImpact();
              return;
            }

            AppHaptics.lightImpact();
            proceedToLogin();
          }
          else if(_horizontalDrag >= 25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            AppHaptics.lightImpact();
            Navigator.pop(context);
          }
        },
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Center(
                child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.max,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 20),
                      // Alternative to step 3, so it shows the same position in the flow.
                      const Padding(
                        padding: EdgeInsets.fromLTRB(10, 0, 10, 24),
                        child: OnboardingStepBar(step: 3, total: 4),
                      ),
                      Text(
                        AppStrings.getLanguagePack().urlLogin_setupPage_LoginViaURlHeader,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: AppColors.getTheme().textColor
                        ),
                      ),
                      const SizedBox(height: 60),
                      Container(
                        padding: const EdgeInsets.all(8),
                        child: TextField(
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.all(18),
                            suffixIcon: Icon(Icons.link_rounded),
                            labelText: AppStrings.getLanguagePack().urlLogin_setupPage_InstituteNeptunUrl,
                            labelStyle: TextStyle(
                              fontSize: 14,
                              color: AppColors.getTheme().textColor.withValues(alpha: .6),
                              fontWeight: FontWeight.w400
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.all(Radius.circular(AppRadius.medium)),
                              borderSide: BorderSide.none
                            ),
                            filled: true,
                            fillColor: AppColors.getTheme().textColor.withValues(alpha: .05)
                          ),
                          style: TextStyle(
                            fontSize: 16,
                            color: AppColors.getTheme().textColor,
                            fontWeight: FontWeight.w600
                          ),
                          autofocus: true,
                          enableSuggestions: false,
                          autocorrect: false,
                          onChanged: (value) {
                            AppHaptics.textEditingImpact();
                            setState(() {
                              _canProceed = false;
                              PageDTO.validatedURL = false;
                            });
                            _rawNeptunURL = value.trim();
                            if(_warnTimer != null){
                              _warnTimer!.cancel();
                            }
                            final isValid = PageDTO.isValidCustomNeptunUrl(_rawNeptunURL);

                            PageDTO.validatedURL = isValid;

                            if(_rawNeptunURL.isEmpty){
                              return;
                            }

                            if(isValid){
                              setState(() {
                                _canProceed = true;
                              });
                              return;
                            }
                            // --- ÚJ LOGIKA VÉGE ---

                            _warnTimer = Timer(const Duration(seconds: 2),(){
                              _showSnackbar(AppStrings.getLanguagePack().urlLogin_setupPage_InstituteNeptunUrlInvalid, 18);
                              AppHaptics.attentionLightImpact();
                            });
                          },
                        ),
                      ),
                      const SizedBox(height: 50),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: Row(
                          mainAxisSize: MainAxisSize.max,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ElevatedButton(
                                onPressed: (){
                                  AppHaptics.lightImpact();
                                  Navigator.pop(context);
                                },
                                style: ButtonStyle(
                                    backgroundColor: WidgetStateProperty.all(AppColors.getTheme().buttonEnabled),
                                    padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.arrow_back_ios_rounded,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    ),
                                    Text(
                                      AppStrings.getLanguagePack().any_setupPage_GoBack,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w400,
                                          fontSize: 12,
                                          color: AppColors.getTheme().textColor
                                      ),
                                    )
                                  ],
                                )
                            ),
                            SizedBox(width: MediaQuery.of(context).size.width / 10),
                            ElevatedButton(
                                onPressed: _canProceed ? (){
                                  AppHaptics.lightImpact();
                                  proceedToLogin();
                                } : (){
                                  _showSnackbar(AppStrings.getLanguagePack().urlLogin_setupPage_InvalidUrl, 5);
                                  AppHaptics.attentionLightImpact();
                                },
                                style: ButtonStyle(
                                    backgroundColor: _canProceed ? WidgetStateProperty.all(AppColors.getTheme().buttonEnabled) : WidgetStateProperty.all(AppColors.getTheme().buttonDisabled),
                                    padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      AppStrings.getLanguagePack().any_setupPage_ProceedLogin,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w400,
                                          fontSize: 12,
                                          color: AppColors.getTheme().textColor
                                      ),
                                    ),
                                    Icon(
                                      Icons.arrow_forward_ios_rounded,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    ),
                                  ],
                                )
                            )
                          ],
                        ),
                      ),
                      const SizedBox(height: 60),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Container(
                              margin: const EdgeInsets.all(15),
                              child: Text(
                                AppStrings.getLanguagePack().urlLogin_setupPage_WhereIsURLHelper,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.getTheme().textColor.withValues(alpha: .6)
                                ),
                              ),
                            ),
                          ),
                          Container(
                            margin: const EdgeInsets.all(15),
                            decoration: BoxDecoration(
                                borderRadius: const BorderRadius.all(Radius.circular(AppRadius.pill)),
                                color: AppColors.getTheme().textColor.withValues(alpha: .06)
                            ),
                            child: IconButton(
                              onPressed: (){
                                _showSnackbar(AppStrings.getLanguagePack().urlLogin_setupPage_WhereIsURLHelperDescription, 18);
                                AppHaptics.attentionLightImpact();
                              },
                              icon: Icon(
                                Icons.question_mark_rounded,
                                color: AppColors.getTheme().textColor.withValues(alpha: .4),
                              ),
                              enableFeedback: true,
                              iconSize: 24,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              ),
            ),
            Visibility(
              visible: _shouldShowSnackbar,
              child: AppSnackbar(text: _snackbarMessage, displayDuration: _displayDuration, changer: (){
                if(!mounted){
                  return;
                }
                AppSnackbar.cancelTimer();
                setState(() {
                  _shouldShowSnackbar = false;
                });
              }, state: _shouldShowSnackbar,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SetupPageLogin extends StatefulWidget{
  const SetupPageLogin({super.key});
  @override
  State<StatefulWidget> createState() => _SetupPageLoginState();
}
class _SetupPageLoginState extends State<SetupPageLogin>{

  String _username = '';
  String _password = '';

  TextEditingController _usernameController = TextEditingController();
  TextEditingController _passwordController = TextEditingController();

  bool _obscureText = true;
  bool _canProceed = false;
  //bool _canGoBack = true;

  bool _isLoading = false;

  bool _paintRed = false;

  Timer? _loadingTimer;
  DateTime? _cooldownUntil;
  Timer? _cooldownTimer;

  int get _cooldownRemaining {
    if (_cooldownUntil == null) return 0;
    final diff = _cooldownUntil!.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    if (seconds <= 0) {
      _cooldownUntil = null;
      return;
    }
    _cooldownUntil = DateTime.now().add(Duration(seconds: seconds));
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_cooldownRemaining <= 0) {
        t.cancel();
        setState(() => _cooldownUntil = null);
      } else {
        setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      setState(() {

      });
    });

    FlutterNativeSplash.remove();

    _username = PageDTO.username ?? "";
    _password = PageDTO.password ?? "";

    _usernameController.text = _username;
    _passwordController.text = _password;

    _canProceed = _password.isNotEmpty && _username.isNotEmpty;
  }

  bool _showNeptunServerError = false;

  Future<void> _performFullCleanReset() async {
    AppHaptics.lightImpact();
    await storage.DataCache.fullCleanReset();
    PageDTO.institutes = null;
    PageDTO.selected = null;
    PageDTO.username = null;
    PageDTO.password = null;
    PageDTO.customURL = null;
    PageDTO.validatedURL = false;
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const onboarding.OnboardingTermsPage()),
      (route) => false,
    );
  }

  Future<void> _offerCleanResetDialog({String? reason}) async {
    if (!mounted) return;
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final theme = AppColors.getTheme();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.rootBackground,
        title: Text(
          hu ? 'Adatok alaphelyzetbe állítása' : 'Reset app data',
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w800, fontSize: 18),
        ),
        content: Text(
          reason ??
              (hu
                  ? 'Ha frissítés vagy újratelepítés után beragadtak a korábbi titkosított adatok, egy érintéssel teljesen törölheted az alkalmazás gyorsítótárát és tisztán újrakezdheted a beállítást.'
                  : 'If encrypted data from a previous install got stuck after an update or reinstall, you can wipe all app data and start fresh from the welcome screen.'),
          style: TextStyle(color: theme.textColor.withValues(alpha: 0.8), fontSize: 14, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              hu ? 'Mégse' : 'Cancel',
              style: TextStyle(color: theme.textColor.withValues(alpha: 0.6)),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: theme.errorRed),
            onPressed: () {
              Navigator.of(ctx).pop();
              _performFullCleanReset();
            },
            child: Text(
              hu ? 'Összes adat törlése és újrakezdés' : 'Wipe all data & start fresh',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void finishLogin(){
    api.Institute selected = api.Institute('ERROR', '');
    try {
      if(PageDTO.validatedURL){
        if(PageDTO.customURL != null && PageDTO.customURL!.isNotEmpty){
          RegExp regex = RegExp(r'/hallgato/login\.aspx');
          var correctedURL = PageDTO.customURL!.trim().toLowerCase();

          if(correctedURL.contains(regex)){
            correctedURL = correctedURL.replaceAll(regex, '/hallgato/MobileService.svc');
            PageDTO.customURL = correctedURL;
          }
          // ÚJ: Óbudai Egyetem linkjének megtisztítása
          else if (correctedURL.contains("uni-obuda.hu/ujhallgato")) {
            correctedURL = correctedURL.replaceAll(RegExp(r'/login/?$'), '');
            PageDTO.customURL = correctedURL;
          }

          selected = api.Institute('URL', PageDTO.customURL!);
        }
      }
      else if (PageDTO.institutes != null && PageDTO.selected != null) {
        for(var item in PageDTO.institutes!){
          if(item.Name == PageDTO.selected){
            selected = item;
            break;
          }
        }
      }
    } catch (_) {}

    if (selected.URL.isEmpty) {
      final fallbackUrl = storage.DataCache.getInstituteUrl() ?? '';
      if (fallbackUrl.isNotEmpty) {
        selected = api.Institute(PageDTO.selected ?? 'URL', fallbackUrl);
      } else {
        _offerCleanResetDialog(
          reason: AppStrings.getCurrentLangCode() == 'hu'
              ? 'Nem található a kiválasztott intézmény címe (érvénytelen gyorsítótár). Töröld az adatokat a tiszta újrakezdéshez.'
              : 'Selected institution URL is missing (invalid cache). Wipe app data to start fresh.',
        );
        return;
      }
    }

    if (_cooldownRemaining > 0) {
      _showSnackbar(
        AppStrings.getCurrentLangCode() == 'hu'
            ? 'Várj $_cooldownRemaining mp-et a következő próbálkozás előtt.'
            : 'Wait ${_cooldownRemaining}s before trying again.',
        4,
      );
      return;
    }

    setState(() {
      _canProceed = false;
      //_canGoBack = false;
      _isLoading = true;
      _showNeptunServerError = false;
    });

    _loadingTimer?.cancel();

    _loadingTimer = Timer(const Duration(seconds: 7), (){
      if(!_isLoading || !mounted){
        return;
      }
      setState(() {
        _showNeptunServerError = true;
      });
    });

    api.InstitutesRequest.validateLoginCredentials(selected, _username.toUpperCase(), _password).then((value) async
    {
      if(value == 1){ // 1: SIKERES BELÉPÉS
        await storage.DataCache.setUsername(_username.toUpperCase());
        await storage.DataCache.setPassword(_password);
        if ((storage.DataCache.getInstituteUrl() ?? '').isEmpty) {
          await storage.DataCache.setInstituteUrl(selected.URL);
        }
        await storage.DataCache.setHasLogin(1);
        BiometricLock.markSessionUnlocked();
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const main_page.HomePage()),
          (route) => false,
        );
        return;
      }
      else if(value == 2){ // 2: 2FA SZÜKSÉGES
        if (!mounted) return;
        setState(() {
          _isLoading = false; // Kikapcsoljuk a töltőképernyőt a 2FA-hoz!
        });
        PopupWidgetHandler(
            mode: 9,
            callback: (kod) async {
              // JAVÍTVA: Hozzáadva az InstitutesRequest és a .toString()
              bool isOk = await api.InstitutesRequest.submitTwoFactorCode( _username.toUpperCase(), _password, kod.toString());

              if (isOk) {
                if (mounted) {
                  PopupWidgetHandler.closePopup(context);
                }

                // Mivel jó a kód, elmentjük az adatokat és beléptetjük
                await storage.DataCache.setUsername(_username.toUpperCase());
                await storage.DataCache.setPassword(_password);
                if ((storage.DataCache.getInstituteUrl() ?? '').isEmpty) {
                  await storage.DataCache.setInstituteUrl(selected.URL);
                }
                await storage.DataCache.setHasLogin(1);
                BiometricLock.markSessionUnlocked();

                if (!mounted) return;
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (context) => const main_page.HomePage()),
                  (route) => false,
                );
              } else {
                // The popup stays open so a wrong code can be retyped without
                // starting the whole login over.
                Fluttertoast.showToast(
                  msg: AppStrings.getCurrentLangCode() == 'hu'
                      ? "Hibás vagy lejárt kód, próbáld újra"
                      : "Wrong or expired code, try again",
                  toastLength: Toast.LENGTH_LONG,
                  gravity: ToastGravity.SNACKBAR,
                  backgroundColor: AppColors.getTheme().rootBackground,
                  textColor: AppColors.getTheme().textColor,
                );
                // Rossz 2FA kód esetén pirosra festjük a beviteli mezőket
                if (!mounted) return;
                setState(() {
                  _paintRed = true;
                  _canProceed = true;
                  _isLoading = false;
                  _showNeptunServerError = false;
                });
              }
            },
            // Cancelled without a valid code: let the user try the login again.
            onCloseCallback: () {
              if (!mounted) return;
              setState(() {
                _isLoading = false;
                _canProceed = _password.isNotEmpty && _username.isNotEmpty;
              });
            },
        );
        PopupWidgetHandler.doPopup(context);
        return;
      }
      else { // 0: HIBÁS JELSZÓ VAGY NEPTUN KÓD
        AppHaptics.attentionLightImpact();
        _failedAttempts++;
        final cooldownSec = PageDTO.loginCooldownSeconds(_failedAttempts);
        if (cooldownSec > 0 && !api.InstitutesRequest.lastLoginWasNetworkFailure) {
          _startCooldown(cooldownSec);
        }

        // Neptun suspends an account after enough failed attempts, and the app used to
        // show every failure as a wrong password, so the obvious response was to try
        // again. Say what the server actually said, and say when to stop.
        final serverSaid = api.InstitutesRequest.lastLoginMessage;
        final diag = api.InstitutesRequest.lastLoginDiagnostics;
        final diagSuffix = (DiagLog.enabled && diag != null && diag.isNotEmpty) ? '\n[$diag]' : '';
        if(api.InstitutesRequest.lastLoginWasNetworkFailure){
          _showSnackbar(
              (AppStrings.getCurrentLangCode() == 'hu'
                  ? 'Nem sikerült elérni a Neptunt. Ez nem a jelszavadon múlik.'
                  : 'Could not reach Neptun. This is not about your password.') +
                  diagSuffix,
              diagSuffix.isEmpty ? 6 : 15);
        }
        else if(serverSaid != null && serverSaid.isNotEmpty){
          _showSnackbar(serverSaid, 8);
        }
        else if(diagSuffix.isNotEmpty){
          _showSnackbar(
              (AppStrings.getCurrentLangCode() == 'hu'
                  ? 'Az ELTE belépés nem sikerült.'
                  : 'ELTE login failed.') +
                  diagSuffix,
              15);
        }
        else if(_failedAttempts >= 3){
          _showSnackbar(
              AppStrings.getCurrentLangCode() == 'hu'
                  ? 'Több sikertelen próbálkozás. A Neptun zárolhatja a fiókodat, ellenőrizd a jelszavad a Neptun weben.'
                  : 'Several failed attempts. Neptun can suspend your account, so check your password on the Neptun website.',
              8);
        }

        if (mounted) {
          setState(() {
            _paintRed = true;
            _canProceed = true;
            _isLoading = false;
            _showNeptunServerError = false;
          });
        }
      }
    }).catchError((Object err) {
      if (mounted) {
        setState(() {
          _paintRed = true;
          _canProceed = true;
          _isLoading = false;
          _showNeptunServerError = false;
        });
        _offerCleanResetDialog(
          reason: AppStrings.getCurrentLangCode() == 'hu'
              ? 'Váratlan hiba történt a belépés során ($err). Szeretnéd törölni a beragadt alkalmazásadatokat és tisztán újrakezdeni?'
              : 'An unexpected error occurred during sign-in ($err). Would you like to wipe all cached app data and start fresh?',
        );
      }
    });
  }

  @override
  void dispose() {
    _loadingTimer?.cancel();
    _cooldownTimer?.cancel();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String _snackbarMessage = "";
  Duration _displayDuration = Duration.zero;
  bool _shouldShowSnackbar = false;

  /// Counted so the app can warn before Neptun locks the account, rather than after.
  int _failedAttempts = 0;

  void _showSnackbar(String text, int displayDurationSec){
    if(!mounted){
      return;
    }
    setState(() {
      _shouldShowSnackbar = true;
      _displayDuration = Duration(seconds: displayDurationSec);
      _snackbarMessage = text;
    });
  }

  String _testLogText() => DiagLog.dump(
        header: 'distribution=${const String.fromEnvironment('NHNK_DISTRIBUTION', defaultValue: 'unset')}',
      );

  Future<void> _copyTestLog() async {
    await Clipboard.setData(ClipboardData(text: _testLogText()));
    AppHaptics.lightImpact();
    Fluttertoast.showToast(
      msg: AppStrings.getCurrentLangCode() == 'hu' ? 'Napló a vágólapra másolva' : 'Log copied',
    );
  }

  Future<void> _saveTestLog() async {
    try {
      final saved = await FilePicker.saveFile(
        dialogTitle: AppStrings.getCurrentLangCode() == 'hu' ? 'Napló mentése' : 'Save log',
        fileName: 'nhnk-teszt-naplo.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode(_testLogText())),
      );
      if (saved != null) {
        Fluttertoast.showToast(
          msg: AppStrings.getCurrentLangCode() == 'hu' ? 'Napló elmentve' : 'Log saved',
        );
      }
    } catch (_) {
      // Saving is best effort; copying always works.
      await _copyTestLog();
    }
  }

  Widget _buildTestLogButtons() {
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    final color = AppColors.getTheme().textColor.withValues(alpha: 0.75);
    return Column(
      children: [
        Text(
          hu
              ? 'Tesztverzió: a napló nem tartalmaz jelszót, tokent vagy személyes adatot.'
              : 'Test build: the log contains no passwords, tokens or personal data.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: color),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _copyTestLog,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(hu ? 'Napló másolása' : 'Copy log'),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _saveTestLog,
              icon: const Icon(Icons.save_alt_rounded, size: 16),
              label: Text(hu ? 'Mentés fájlba' : 'Save to file'),
            ),
          ],
        ),
      ],
    );
  }

  double _horizontalDrag = 0;
  bool _dragDebounce = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GestureDetector(
        onHorizontalDragStart: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragEnd: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragUpdate: (e){
          _horizontalDrag += e.delta.dx;
          if(_horizontalDrag <= -25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            if(!_canProceed){
              _showSnackbar(AppStrings.getLanguagePack().loginPage_setupPage_InvalidCredentials, 5);
              AppHaptics.attentionLightImpact();
              return;
            }

            AppHaptics.lightImpact();
            finishLogin();
          }
          else if(_horizontalDrag >= 25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            AppHaptics.lightImpact();
            Navigator.pop(context);
          }
        },
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Center(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    mainAxisSize: MainAxisSize.max,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 20),
                      // Last step of the onboarding flow, so it carries the same bar.
                      const Padding(
                        padding: EdgeInsets.fromLTRB(10, 0, 10, 24),
                        child: OnboardingStepBar(step: 4, total: 4),
                      ),
                      Text(
                        AppStrings.getLanguagePack().loginPage_setupPage_LoginHeaderText,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: AppColors.getTheme().textColor
                        ),
                      ),
                      const SizedBox(height: 60),
                      Row(
                        mainAxisSize: MainAxisSize.max,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.house_rounded,
                            color: AppColors.getTheme().textColor.withValues(alpha: .2),
                            size: 22,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              PageDTO.validatedURL ? PageDTO.customURL!.replaceAll(RegExp(r'/hallgato/login\.aspx'), '').replaceAll(RegExp(r'/hallgato/MobileService\.svc'), "").replaceAll("https://", '') : (PageDTO.selected ?? AppStrings.getLanguagePack().loginPage_setupPage_ActivityCacheInvalidHelper),
                              textAlign: TextAlign.start,
                              style: TextStyle(
                                  color: AppColors.getTheme().textColor.withValues(alpha: .2),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600
                              ),
                            ),
                          )
                        ],
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.max,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: TextField(
                              decoration: InputDecoration(
                                contentPadding: const EdgeInsets.all(18),
                                suffixIcon: Icon(
                                    Icons.person_2_rounded,
                                    color: _paintRed ?AppColors.getTheme().errorRed : AppColors.getTheme().textColor),
                                labelText: AppStrings.getLanguagePack().loginPage_setupPage_NeptunCode,
                                labelStyle: TextStyle(
                                    fontSize: 14,
                                    color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    fontWeight: FontWeight.w400
                                ),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.all(Radius.circular(AppRadius.medium)),
                                    borderSide: BorderSide.none
                                ),
                                filled: true,
                                fillColor: AppColors.getTheme().textColor.withValues(alpha: .05)
                            ),
                              autofocus: true,
                              enableSuggestions: false,
                              autocorrect: false,
                              controller: _usernameController,
                              textInputAction: TextInputAction.next,
                              style: TextStyle(
                                color: _paintRed ? AppColors.getTheme().errorRed : AppColors.getTheme().textColor,
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                              onChanged: (value) {
                                AppHaptics.textEditingImpact();
                                _username = value;
                                setState(() {
                                  _canProceed = _password.isNotEmpty && _username.isNotEmpty;
                                  _paintRed = false;
                                });
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: TextField(
                              decoration: InputDecoration(
                                contentPadding: const EdgeInsets.all(18),
                                suffixIcon: IconButton(
                                    icon: Icon(
                                        _obscureText ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                                        color: _paintRed ? AppColors.getTheme().errorRed : AppColors.getTheme().textColor),
                                    onPressed: () {
                                      AppHaptics.lightImpact();
                                      setState(() {
                                        _obscureText = !_obscureText; // Toggle the password visibility
                                      });
                                    }),
                                labelText: AppStrings.getLanguagePack().loginPage_setupPage_Password,
                                labelStyle: TextStyle(
                                    fontSize: 14,
                                    color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    fontWeight: FontWeight.w400
                                ),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.all(Radius.circular(AppRadius.medium)),
                                    borderSide: BorderSide.none
                                ),
                                filled: true,
                                fillColor: AppColors.getTheme().textColor.withValues(alpha: .05)
                              ),
                              controller: _passwordController,
                              obscureText: _obscureText,
                              enableSuggestions: false,
                              autocorrect: false,
                              style: TextStyle(
                                color: _paintRed ? AppColors.getTheme().errorRed : AppColors.getTheme().textColor,
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                              onChanged: (value) {
                                AppHaptics.textEditingImpact();
                                _password = value;
                                setState(() {
                                  _canProceed = _password.isNotEmpty && _username.isNotEmpty;
                                  _paintRed = false;
                                });
                              },
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _paintRed ? AppStrings.getLanguagePack().loginPage_setupPage_InvalidCredentialsEntered : "",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: _paintRed ? AppColors.getTheme().errorRed : AppColors.getTheme().textColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 12
                            ),
                          ),
                          const SizedBox(height: 50),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const AlwaysScrollableScrollPhysics(),
                            child: Row(
                              mainAxisSize: MainAxisSize.max,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                ElevatedButton(
                                    onPressed: (){
                                      AppHaptics.lightImpact();
                                      Navigator.pop(context);
                                    },
                                    style: ButtonStyle(
                                        backgroundColor: WidgetStateProperty.all(AppColors.getTheme().buttonEnabled),
                                        padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.arrow_back_ios_rounded,
                                          color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                        ),
                                        Text(
                                          AppStrings.getLanguagePack().any_setupPage_GoBack,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontWeight: FontWeight.w400,
                                              fontSize: 12,
                                              color: AppColors.getTheme().textColor
                                          ),
                                        )
                                      ],
                                    )
                                ),
                                SizedBox(width: MediaQuery.of(context).size.width / 11),
                                ElevatedButton(
                                    onPressed: (_canProceed && _cooldownRemaining == 0) ? (){
                                      AppHaptics.lightImpact();
                                      finishLogin();
                                    } : (){
                                      if (_cooldownRemaining > 0) {
                                        _showSnackbar(
                                          AppStrings.getCurrentLangCode() == 'hu'
                                              ? 'Várj $_cooldownRemaining mp-et a következő próbálkozás előtt.'
                                              : 'Wait ${_cooldownRemaining}s before trying again.',
                                          4,
                                        );
                                      } else {
                                        _showSnackbar(AppStrings.getLanguagePack().loginPage_setupPage_InvalidCredentials, 5);
                                      }
                                      AppHaptics.attentionLightImpact();
                                    },
                                    style: ButtonStyle(
                                        backgroundColor: (_canProceed && _cooldownRemaining == 0) ? WidgetStateProperty.all(AppColors.getTheme().buttonEnabled) : WidgetStateProperty.all(AppColors.getTheme().buttonDisabled),
                                        padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _cooldownRemaining > 0
                                              ? '${_cooldownRemaining}s'
                                              : AppStrings.getLanguagePack().loginPage_setupPage_LogInButton,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontWeight: FontWeight.w400,
                                              fontSize: 12,
                                              color: AppColors.getTheme().textColor
                                          ),
                                        ),
                                        Icon(
                                          Icons.arrow_forward_ios_rounded,
                                          color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                        ),
                                      ],
                                      )
                                  )
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),
                            TextButton.icon(
                              onPressed: () => _offerCleanResetDialog(),
                              icon: Icon(
                                Icons.restart_alt_rounded,
                                size: 18,
                                color: _paintRed
                                    ? AppColors.getTheme().errorRed
                                    : AppColors.getTheme().textColor.withValues(alpha: 0.55),
                              ),
                              label: Text(
                                AppStrings.getCurrentLangCode() == 'hu'
                                    ? 'Belépési hiba? Összes adat törlése és tiszta újrakezdés'
                                    : 'Trouble signing in? Wipe all data & start fresh',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: _paintRed ? FontWeight.w700 : FontWeight.w500,
                                  color: _paintRed
                                      ? AppColors.getTheme().errorRed
                                      : AppColors.getTheme().textColor.withValues(alpha: 0.55),
                                ),
                              ),
                            ),
                            // Pre-release test builds only (NHNK_DEBUG_LOG); compile-time
                            // false everywhere else, so this never shows in a store build.
                            if (DiagLog.enabled) ...[
                              const SizedBox(height: 12),
                              _buildTestLogButtons(),
                            ],
                          ],
                        )
                    ],
                  ),
                ),
              ),
            ),
            Visibility(
              visible: _shouldShowSnackbar,
              child: AppSnackbar(text: _snackbarMessage, displayDuration: _displayDuration, /*dragAmmount: _snackbarDelta,*/ changer: (){
                if(!mounted){
                  return;
                }
                AppSnackbar.cancelTimer();
                setState(() {
                  _shouldShowSnackbar = false;
                });
              }, state: _shouldShowSnackbar,
              ),
            ),
            Visibility(
              visible: _isLoading,
              child: Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: Container(
                      color: Colors.black.withValues(alpha: 0.4),
                      child: Column(
                        mainAxisSize: MainAxisSize.max,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              AppStrings.getLanguagePack().loginPage_setupPage_LoginInProgress,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.getTheme().textColor,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 28
                              ),
                            ),
                          ),
                          const SizedBox(height: 60),
                          Center(
                            child: CircularProgressIndicator(
                              color: AppColors.getTheme().textColor,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              api.Generic.randomLoadingComment(DataCache.getNeedFamilyFriendlyComments()!),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                  fontWeight: FontWeight.w300,
                                  fontSize: 10
                              ),
                            ),
                          ),
                          const SizedBox(height: 60),
                          Visibility(
                            visible: _showNeptunServerError,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 20),
                              child: Text(
                                AppStrings.getLanguagePack().loginPage_setupPage_LoginInProgressSlow,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: AppColors.getTheme().textColor.withValues(alpha: .3),
                                    fontWeight: FontWeight.w300,
                                    fontSize: 14
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SetupPageCalendarLogin extends StatefulWidget{
  const SetupPageCalendarLogin({super.key});
  @override
  State<StatefulWidget> createState() => _SetupPageURLCalendarState();
}
class _SetupPageURLCalendarState extends State<SetupPageCalendarLogin>{

  bool _canProceed = false;

  void proceedToLogin(){
    if(!_canProceed){
      return;
    }

    ICSCalendar.getFirstEventStartMs().whenComplete(() async {
      await storage.DataCache.setUsername('');
      await storage.DataCache.setPassword('');
      await storage.DataCache.setInstituteUrl('');
      await storage.DataCache.setHasLogin(1);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const main_page.HomePage()),
        (route) => false,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: AppColors.isDarktheme() ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: AppColors.getTheme().rootBackground, // navigation bar color
      statusBarColor: AppColors.getTheme().rootBackground, // status bar color
    ));

    AppColors.subThemeChangeCallback((){
      if(!mounted){
        return;
      }
      setState(() {

      });
    });

    FlutterNativeSplash.remove();

    setState(() {
      _canProceed = storage.DataCache.getHasICSFile() ?? false;
    });
  }

  String _snackbarMessage = "";
  Duration _displayDuration = Duration.zero;
  bool _shouldShowSnackbar = false;

  void _showSnackbar(String text, int displayDurationSec){
    if(!mounted){
      return;
    }
    setState(() {
      _shouldShowSnackbar = true;
      _displayDuration = Duration(seconds: displayDurationSec);
      _snackbarMessage = text;
    });
  }

  void _onICSImported(bool status){
    if(!status){
      _showSnackbar(AppStrings.getLanguagePack().calendarLogin_setupPage_InvalidFile, 5);
      return;
    }
    setState(() {
      _canProceed = true;
    });
  }

  double _horizontalDrag = 0;
  bool _dragDebounce = false;
  //Timer?_warnTimer;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: GestureDetector(
        onHorizontalDragStart: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragEnd: (_){
          _horizontalDrag = 0;
          _dragDebounce = false;
        },
        onHorizontalDragUpdate: (e){
          _horizontalDrag += e.delta.dx;
          if(_horizontalDrag <= -25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            if(!_canProceed){
              _showSnackbar(AppStrings.getLanguagePack().calendarLogin_setupPage_InvalidFile, 5);
              AppHaptics.attentionLightImpact();
              return;
            }

            AppHaptics.lightImpact();
            proceedToLogin();
          }
          else if(_horizontalDrag >= 25 && !_dragDebounce){
            _horizontalDrag = 0;
            _dragDebounce = true;

            AppHaptics.lightImpact();
            Navigator.pop(context);
          }
        },
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Center(
              child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.max,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const SizedBox(height: 40),
                        Text(
                          AppStrings.getLanguagePack().calendarLogin_setupPage_LoginViaICSHeader,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: AppColors.getTheme().textColor
                          ),
                        ),
                        const SizedBox(height: 60),
                        Container(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                AppStrings.getLanguagePack().calendarLogin_setupPage_ImportICSFileHelpText,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 14,
                                    color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                    fontWeight: FontWeight.w600
                                ),
                              ),
                              SizedBox(height: 12),
                              FilledButton(
                                onPressed: () {
                                  AppHaptics.lightImpact();
                                  IcsImportHelper.onCalendarUploadAction(_onICSImported); //toast ha szar ics
                                },
                                child: Container(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.max,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.upload_file_rounded,
                                        color: AppColors.getTheme().textColor,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        AppStrings.getLanguagePack().calendarLogin_setupPage_ImportICSFileButton
                                      )
                                    ]
                                  ),
                                ),
                                style: ButtonStyle(
                                  foregroundColor: WidgetStateProperty.all(AppColors.getTheme().textColor),
                                  backgroundColor: WidgetStateProperty.all(AppColors.getTheme().textColor.withValues(alpha: .05)),
                                  surfaceTintColor: WidgetStateProperty.all(Colors.transparent),
                                  shadowColor: WidgetStateProperty.all(Colors.transparent),
                                  overlayColor: WidgetStateProperty.all(AppColors.getTheme().textColor.withValues(alpha: .05)),
                                  padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20)),
                                  side: WidgetStateProperty.all(BorderSide(
                                    color: AppColors.getTheme().primary,
                                    width: 1
                                  ))
                                ),
                              )
                            ],
                          ),
                        ),
                        const SizedBox(height: 50),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const AlwaysScrollableScrollPhysics(),
                          child: Row(
                            mainAxisSize: MainAxisSize.max,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              ElevatedButton(
                                  onPressed: (){
                                    AppHaptics.lightImpact();
                                    Navigator.pop(context);
                                  },
                                  style: ButtonStyle(
                                      backgroundColor: WidgetStateProperty.all(AppColors.getTheme().buttonEnabled),
                                      padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.arrow_back_ios_rounded,
                                        color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                      ),
                                      Text(
                                        AppStrings.getLanguagePack().any_setupPage_GoBack,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            fontWeight: FontWeight.w400,
                                            fontSize: 12,
                                            color: AppColors.getTheme().textColor
                                        ),
                                      )
                                    ],
                                  )
                              ),
                              SizedBox(width: MediaQuery.of(context).size.width / 10),
                              ElevatedButton(
                                  onPressed: _canProceed ? (){
                                    AppHaptics.lightImpact();
                                    proceedToLogin();
                                  } : (){
                                    _showSnackbar(AppStrings.getLanguagePack().calendarLogin_setupPage_InvalidFile, 5);
                                    AppHaptics.attentionLightImpact();
                                  },
                                  style: ButtonStyle(
                                      backgroundColor: _canProceed ? WidgetStateProperty.all(AppColors.getTheme().buttonEnabled) : WidgetStateProperty.all(AppColors.getTheme().buttonDisabled),
                                      padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 35, vertical: 20))
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        AppStrings.getLanguagePack().any_setupPage_ProceedLogin,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            fontWeight: FontWeight.w400,
                                            fontSize: 12,
                                            color: AppColors.getTheme().textColor
                                        ),
                                      ),
                                      Icon(
                                        Icons.arrow_forward_ios_rounded,
                                        color: AppColors.getTheme().textColor.withValues(alpha: .6),
                                      ),
                                    ],
                                  )
                              )
                            ],
                          ),
                        ),
                        const SizedBox(height: 60),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Container(
                                margin: const EdgeInsets.all(15),
                                child: Text(
                                  AppStrings.getLanguagePack().calendarLogin_setupPage_WhereIsICSHelper,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: AppColors.getTheme().textColor.withValues(alpha: .6)
                                  ),
                                ),
                              ),
                            ),
                            Container(
                              margin: const EdgeInsets.all(15),
                              decoration: BoxDecoration(
                                  borderRadius: const BorderRadius.all(Radius.circular(AppRadius.pill)),
                                  color: AppColors.getTheme().textColor.withValues(alpha: .06)
                              ),
                              child: IconButton(
                                onPressed: (){
                                  _showSnackbar(AppStrings.getLanguagePack().calendarLogin_setupPage_WhereIsICSHelperDescription, 18);
                                  AppHaptics.attentionLightImpact();
                                },
                                icon: Icon(
                                  Icons.question_mark_rounded,
                                  color: AppColors.getTheme().textColor.withValues(alpha: .4),
                                ),
                                enableFeedback: true,
                                iconSize: 24,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
              ),
            ),
            Visibility(
              visible: _shouldShowSnackbar,
              child: AppSnackbar(text: _snackbarMessage, displayDuration: _displayDuration, /*dragAmmount: _snackbarDelta,*/ changer: (){
                if(!mounted){
                  return;
                }
                AppSnackbar.cancelTimer();
                setState(() {
                  _shouldShowSnackbar = false;
                });
              }, state: _shouldShowSnackbar,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
class PageDTO{
  static List<api.Institute>? institutes;
  static String? selected;
  static String? username;
  static String? password;
  static String? customURL;
  static bool validatedURL = false;

  static final RegExp _legacyPath = RegExp(r'/hallgato/login\.aspx$', caseSensitive: false);
  static final RegExp _trailingLogin = RegExp(r'/login/?$', caseSensitive: false);

  static bool isValidCustomNeptunUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    // https only: the password is sent to this address, so plain http is never accepted.
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.host.isEmpty || !uri.host.contains('.')) return false;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return segments.isNotEmpty;
  }

  static String normalizeCustomNeptunUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (_legacyPath.hasMatch(trimmed)) {
      return trimmed.replaceFirst(RegExp(r'/login\.aspx$', caseSensitive: false), '/MobileService.svc');
    }
    trimmed = trimmed.replaceFirst(_trailingLogin, '');
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static int loginCooldownSeconds(int failedAttempts) {
    if (failedAttempts < 3) return 0;
    final exp = failedAttempts - 3;
    final raw = 15 * (1 << (exp > 10 ? 10 : exp));
    return raw > 300 ? 300 : raw;
  }
}