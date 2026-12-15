package com.swapnilailabs.freefall;
import java.util.*;
final class CapabilityProfile {
 enum Level { LAUNCH, ROUTE, MANUAL }
 final String pkg,label,version; final Level level; final List<String> actions; final boolean shareHandler,webHandler;
 CapabilityProfile(String pkg,String label,String version,boolean share,boolean web){
 this.pkg=pkg;this.label=label;this.version=version;this.shareHandler=share;this.webHandler=web;
 ArrayList<String> a=new ArrayList<>();if(TaskRoute.allowed(pkg))a.add("open");
 if("com.google.android.youtube".equals(pkg))a.add("search");
 if("com.android.chrome".equals(pkg))a.add("web search");
 if("com.google.android.apps.maps".equals(pkg))a.add("place search");
 level=a.isEmpty()?Level.MANUAL:a.size()==1?Level.LAUNCH:Level.ROUTE;
 actions=Collections.unmodifiableList(a);
 }
 boolean supports(String action){return actions.contains(action);}
 String key(){return pkg+"@"+version;}
}