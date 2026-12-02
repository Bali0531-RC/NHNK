import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:nhnk/haptics.dart';
import 'package:nhnk/language.dart';
import 'package:url_launcher/url_launcher.dart';
import 'html_message_view.dart';

import '../colors.dart';
import 'package:nhnk/platform_support.dart';

class ClickableTextSpan extends StatelessWidget{
  final VoidCallback callback;
  final String text;
  final TextStyle style;

  const ClickableTextSpan({super.key, required this.callback, required this.text, required this.style});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: (){
        AppHaptics.lightImpact();
        callback();
      },
      child: Text(
        text,
        style: style,
      ),
      onLongPress: ()async{
        AppHaptics.attentionLightImpact();
        await Clipboard.setData(ClipboardData(text: text));
        if(!AppPlatform.isMobile){
          return;
        }
        Fluttertoast.showToast(
          msg: AppStrings.getLanguagePack().clickableText_OnCopy,
          toastLength: Toast.LENGTH_SHORT,
          fontSize: 14,
          gravity: ToastGravity.SNACKBAR,
          backgroundColor: AppColors.getTheme().rootBackground,
          textColor: AppColors.getTheme().textColor,
        );
      },
    );
  }

  static WidgetSpan getNewClickableSpan(VoidCallback callback, String text, TextStyle style){
    return WidgetSpan(child: ClickableTextSpan(callback: callback, text: text, style: style));
  }

  static TextStyle getStockStyle(){
    return TextStyle(color: AppColors.getTheme().onSecondaryContainer, decoration: TextDecoration.underline, decorationColor: AppColors.getTheme().onSecondaryContainer);
  }

  static VoidCallback getNewOpenLinkCallback(String text){
    return ()async{
      if(!AppPlatform.isMobile){
        return;
      }
      // Link text comes from message bodies, so only web and mail links are followed.
      final url = HtmlMessageView.safeUri(text);
      if(url == null){
        return;
      }
      await launchUrl(url);
    };
  }
}