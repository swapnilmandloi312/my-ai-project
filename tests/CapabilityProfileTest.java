package com.swapnilailabs.freefall;
public class CapabilityProfileTest{
 static int n; static void ok(boolean b){if(!b)throw new AssertionError("case "+n);n++;}
 public static void main(String[] args){
 CapabilityProfile yt=new CapabilityProfile("com.google.android.youtube","YouTube","1",false,true);
 ok(yt.supports("open"));ok(yt.supports("search"));ok(yt.level==CapabilityProfile.Level.ROUTE);
 CapabilityProfile s=new CapabilityProfile("com.spotify.music","Spotify","2",true,true);
 ok(s.supports("open"));ok(!s.supports("play"));ok(s.level==CapabilityProfile.Level.LAUNCH);
 for(String p:new String[]{"com.phonepe.app","net.one97.paytm","com.google.android.apps.nbu.paisa.user","unknown","com.fake.youtube"}){CapabilityProfile x=new CapabilityProfile(p,"YouTube","1",true,true);ok(x.level==CapabilityProfile.Level.MANUAL);ok(x.actions.isEmpty());}
 ok(!yt.key().equals(new CapabilityProfile(yt.pkg,yt.label,"2",false,true).key()));
 System.out.println(n+" capability registry assertions passed");}
}