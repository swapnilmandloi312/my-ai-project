package com.swapnilailabs.freefall;
public class TaskRouteTest{
 static void eq(String s,String k,String q){TaskRoute r=TaskRoute.parse(s);if(r==null||!r.kind.equals(k)||!r.query.equals(q))throw new AssertionError(s);}
 public static void main(String[] x){
 eq("open YouTube and search for Varun maya","youtube","Varun maya");
 eq("search YouTube for Python","youtube","Python");
 eq("open Maps and find Pune","maps","Pune");
 eq("open Chrome and search for n8n","web","n8n");
 eq("go home","home","");eq("open WhatsApp","open","WhatsApp");
 if(TaskRoute.parse("open WhatsApp and send money")!=null||TaskRoute.parse("search YouTube for")!=null||TaskRoute.parse(null)!=null)throw new AssertionError("invalid command");
 if(!TaskRoute.allowed("com.google.android.youtube")||TaskRoute.allowed("com.phonepe.app")||TaskRoute.allowed("net.one97.paytm")||TaskRoute.allowed("com.google.android.apps.nbu.paisa.user")||TaskRoute.allowed("unknown"))throw new AssertionError("allowlist");
 System.out.println("14 compound command and allowlist assertions passed");
 }
}