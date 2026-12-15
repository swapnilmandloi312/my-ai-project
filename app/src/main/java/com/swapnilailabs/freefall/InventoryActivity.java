package com.swapnilailabs.freefall;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.*;
import android.net.Uri;
import android.os.Bundle;
import android.widget.*;
import java.util.*;
public final class InventoryActivity extends Activity{
 private LinearLayout rows;private TextView summary;private Button scan;
 @Override public void onCreate(Bundle b){super.onCreate(b);ScrollView sc=new ScrollView(this);sc.setFitsSystemWindows(true);LinearLayout root=new LinearLayout(this);root.setOrientation(1);root.setPadding(dp(20),dp(24),dp(20),dp(24));root.setBackgroundColor(0xff0d1117);sc.addView(root);setContentView(sc);
 root.addView(label("FREEFALL / CAPABILITY DISCOVERY",22,0xff00f5d4));
 root.addView(label("Discover launchable apps visible to Android. No private app data is read; inventory stays in memory and is not uploaded. Handler observations are not verified task support. Unknown apps are manual-only.",14,0xffb0beca));
 scan=new Button(this);scan.setText("Scan / refresh installed apps");scan.setOnClickListener(v->discover());root.addView(scan);
 summary=label("Scan not started.",15,0xffffffff);root.addView(summary);rows=new LinearLayout(this);rows.setOrientation(1);root.addView(rows);}
 private int dp(int n){return (int)(n*getResources().getDisplayMetrics().density+.5f);}
 private TextView label(String s,int size,int c){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(c);t.setPadding(0,dp(7),0,dp(7));return t;}
 private boolean handler(PackageManager pm,Intent i,String p){try{return !pm.queryIntentActivities(i.setPackage(p),PackageManager.MATCH_DEFAULT_ONLY).isEmpty();}catch(RuntimeException e){return false;}}
 private void discover(){scan.setEnabled(false);summary.setText("Discovering visible launcher apps…");new Thread(()->{try{
 PackageManager pm=getPackageManager();TreeMap<String,CapabilityProfile> found=new TreeMap<>();
 Intent launcher=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
 for(ResolveInfo ri:pm.queryIntentActivities(launcher,0)){if(ri.activityInfo==null)continue;String p=ri.activityInfo.packageName;if(p.equals(getPackageName())||found.containsKey(p))continue;
 String version="unknown";try{PackageInfo pi=pm.getPackageInfo(p,0);version=(pi.versionName==null?"":pi.versionName)+"/"+(android.os.Build.VERSION.SDK_INT>=28?pi.getLongVersionCode():pi.versionCode);}catch(PackageManager.NameNotFoundException ignored){}
 boolean share=handler(pm,new Intent(Intent.ACTION_SEND).setType("text/plain"),p);
 boolean web=handler(pm,new Intent(Intent.ACTION_VIEW,Uri.parse("https://example.com")).addCategory(Intent.CATEGORY_BROWSABLE),p);
 found.put(p,new CapabilityProfile(p,ri.loadLabel(pm).toString(),version,share,web));}
 ArrayList<CapabilityProfile> list=new ArrayList<>(found.values());list.sort(Comparator.comparing((CapabilityProfile p)->p.label,String.CASE_INSENSITIVE_ORDER));
 runOnUiThread(()->{if(isDestroyed())return;rows.removeAllViews();int manual=0,route=0,launch=0;for(CapabilityProfile p:list){if(p.level==CapabilityProfile.Level.MANUAL)manual++;else if(p.level==CapabilityProfile.Level.ROUTE)route++;else launch++;
 String state=p.level==CapabilityProfile.Level.MANUAL?"MANUAL ONLY — no operator actions":p.level==CapabilityProfile.Level.ROUTE?"ROUTE REGISTERED — not device verified":"LAUNCH REGISTERED — not device verified";
 rows.addView(label(p.label+"  /  "+state+"\n"+p.key()+"\nRegistered: "+(p.actions.isEmpty()?"none":String.join(", ",p.actions))+"\nObserved handlers: "+(p.shareHandler?"text share ":"")+(p.webHandler?"web link":"")+(p.shareHandler||p.webHandler?" (unverified)":"none"),14,p.level==CapabilityProfile.Level.MANUAL?0xffb0beca:0xff00f5d4));}
 summary.setText(list.size()+" visible launchable apps\n"+route+" route registered | "+launch+" launch registered | "+manual+" manual only");scan.setEnabled(true);});
 }catch(Exception e){runOnUiThread(()->{if(!isDestroyed()){summary.setText("Discovery failed; retry.");scan.setEnabled(true);}});}}).start();}
}