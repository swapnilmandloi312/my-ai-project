package com.swapnilailabs.freefall;
import java.util.*;
import java.util.regex.*;
final class TaskRoute {
 final String kind,query;
 TaskRoute(String k,String q){kind=k;query=q;}
 private static final Set<String> ALLOWED=new HashSet<>(Arrays.asList("com.google.android.youtube","com.android.chrome","com.google.android.apps.maps","com.google.android.apps.photos","com.google.android.calendar","com.google.android.keep","com.google.android.deskclock","com.google.android.calculator","com.android.calculator2","com.spotify.music","com.whatsapp","com.instagram.android","org.telegram.messenger","com.google.android.gm","com.google.android.apps.youtube.music"));
 static boolean allowed(String pkg){return ALLOWED.contains(pkg);}
 static TaskRoute parse(String raw){
 if(raw==null||raw.length()>300)return null;String s=raw.trim();
 if(s.equalsIgnoreCase("home")||s.equalsIgnoreCase("go home"))return new TaskRoute("home","");
 String[][] rules={
 {"youtube","(?:open\\s+youtube\\s+(?:and|then)\\s+search(?:\\s+for)?|search\\s+youtube(?:\\s+for)?|youtube\\s+search(?:\\s+for)?)\\s+(.+)"},
 {"maps","(?:open\\s+(?:google\\s+)?maps\\s+(?:and|then)\\s+(?:search(?:\\s+for)?|find)|search\\s+(?:google\\s+)?maps(?:\\s+for)?|map)\\s+(.+)"},
 {"web","(?:open\\s+(?:chrome|google)\\s+(?:and|then)\\s+search(?:\\s+for)?|search(?:\\s+for)?)\\s+(.+)"},
 {"open","open\\s+(.+)"}
 };
 for(String[] rule:rules){Matcher m=Pattern.compile(rule[1],Pattern.CASE_INSENSITIVE).matcher(s);if(m.matches()){String q=m.group(1).trim();if(q.isEmpty()||q.equalsIgnoreCase("for"))return null;if(rule[0].equals("open")&&q.matches("(?i).*\\b(and|then)\\b.*"))return null;return new TaskRoute(rule[0],q);}}
 return null;
 }
}