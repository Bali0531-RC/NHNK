/// A bare link in running text without the punctuation of the sentence around it.
String trimLinkPunctuation(String url) {
  var end = url.length;
  while (end > 0) {
    final c = url[end - 1];
    if ('.,!?:'.contains(c)) {
      end--;
    } else if (c == ';' && !RegExp(r'&#?\w+;$').hasMatch(url.substring(0, end))) {
      end--;
    } else if ((c == ')' || c == ']') && !url.substring(0, end - 1).contains(c == ')' ? '(' : '[')) {
      end--;
    } else {
      break;
    }
  }
  return url.substring(0, end);
}
