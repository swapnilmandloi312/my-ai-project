package com.swapnilailabs.freefall;
import java.util.*;
final class OperatorRules {
 static final Set<String> PACKAGES=Collections.unmodifiableSet(new HashSet<>(Arrays.asList("com.google.android.youtube","com.google.android.apps.maps","com.spotify.music","com.google.android.calculator","com.android.calculator2","com.google.android.deskclock")));
 static final Set<String> BUTTONS=Collections.unmodifiableSet(new HashSet<>(Arrays.asList("search","play","pause","next","previous","next video","previous video","play video","pause video","close search","clear search","clear","backspace","show more","show less")));
 static boolean allowed(String p){return PACKAGES.contains(p);}
 static String norm(String s){return s==null?"":s.trim().toLowerCase(Locale.ROOT);}
 static boolean safeButton(String s){return BUTTONS.contains(norm(s));}
 static String parse(String s){String n=norm(s);if(n.equals("scroll down")||n.equals("scroll up")||n.equals("back")||n.equals("go back")||n.equals("inspect controls"))return n;if(n.startsWith("tap ")&&safeButton(n.substring(4)))return n;if(n.startsWith("search for ")&&s.trim().length()>11&&s.length()<=220)return "query";if(n.startsWith("type search ")&&s.trim().length()>12&&s.length()<=220)return "query";return null;}
 static boolean queryField(String id,String hint){String n=norm(id)+" "+norm(hint);return n.contains("search")||n.contains("query");}
 static boolean sameTarget(String expected,int win,String actual,int active){return allowed(expected)&&expected.equals(actual)&&win>=0&&win==active;}
}