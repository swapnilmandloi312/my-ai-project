package com.swapnilailabs.freefall;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Bundle;
import android.speech.RecognizerIntent;
import android.view.View;
import android.widget.*;
import java.util.*;
public final class MainActivity extends Activity {
 private EditText input; private TextView status; private CheckBox direct;
 @Override public void onCreate(Bundle state){
 super.onCreate(state);
 ScrollView sc=new ScrollView(this);sc.setFitsSystemWindows(true);
 LinearLayout body=new LinearLayout(this);body.setOrientation(1);body.setPadding(dp(24),dp(32),dp(24),dp(24));body.setBackgroundColor(0xff0d1117);sc.addView(body);setContentView(sc);
 body.addView(label("SWAPNIL AI LABS / EXPERIMENT 01",13,0xff00f5d4));
 body.addView(label("FREEFALL\nUniversal",42,0xffffffff));body.addView(label("Speak. Search. Launch.",18,0xffa9b8c9));
 button(body,"Discover installed apps",v->startActivity(new Intent(this,InventoryActivity.class)));button(body,"Open screen assistant",v->startActivity(new Intent(this,VisionActivity.class)));body.addView(label("Screen assistant uses explicit sharing consent. No accessibility service or overlay. Android speech may use the network.",14,0xffa9b8c9));
 input=new EditText(this);input.setHint("Open Chrome");input.setHintTextColor(0xff8796a8);input.setTextColor(0xffffffff);input.setMaxLines(3);body.addView(input);
 direct=new CheckBox(this);direct.setText("Direct voice mode (approved apps only)");direct.setTextColor(0xffffffff);body.addView(direct);button(body,"Speak command",v->voice());button(body,"Keyboard microphone / type",v->keyboard());button(body,"Run typed command",v->runCommand());button(body,"Choose installed app",v->choose());
 status=label("READY",14,0xff00f5d4);body.addView(status);
 body.addView(label("TRY THESE\nOpen Chrome\nOpen YouTube and search for Varun Maya\nSearch Android automation\nMap Pune railway station\nGo home",16,0xffa9b8c9));
 body.addView(label("Direct mode uses a fixed app allowlist. Banking, unknown apps, payments, messaging actions and arbitrary taps are not automated. Screen assistant provides guidance only.",14,0xffa9b8c9));
 }
 private int dp(int n){return (int)(n*getResources().getDisplayMetrics().density+.5f);}
 private TextView label(String s,int size,int color){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(color);t.setPadding(0,dp(8),0,dp(8));return t;}
 private void button(LinearLayout l,String s,View.OnClickListener f){Button b=new Button(this);b.setText(s);b.setAllCaps(false);b.setOnClickListener(f);l.addView(b);}
 private void voice(){try{Intent i=new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);i.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);i.putExtra(RecognizerIntent.EXTRA_PROMPT,"Say a Freefall command");startActivityForResult(i,7);}catch(Exception e){status.setText("Speech provider unavailable. Use keyboard microphone or type.");keyboard();}}
 @Override protected void onActivityResult(int req,int res,Intent data){super.onActivityResult(req,res,data);if(req!=7)return;if(res==RESULT_OK&&data!=null){ArrayList<String> list=data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);if(list!=null&&!list.isEmpty()){input.setText(list.get(0));if(direct.isChecked()){runCommand();}else status.setText("Voice received. Tap Run, or enable direct voice mode.");return;}}status.setText("No speech result. Try keyboard microphone or type.");keyboard();}
 private void keyboard(){input.requestFocus();input.post(()->{android.view.inputmethod.InputMethodManager imm=getSystemService(android.view.inputmethod.InputMethodManager.class);if(imm!=null)imm.showSoftInput(input,android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT);});}
 private List<ResolveInfo> apps(){return getPackageManager().queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER),0);}
 private String name(ResolveInfo r){return r.loadLabel(getPackageManager()).toString();}
 private void choose(){List<ResolveInfo> list=new ArrayList<>(apps());list.removeIf(r->!TaskRoute.allowed(r.activityInfo.packageName));list.sort(Comparator.comparing(this::name,String.CASE_INSENSITIVE_ORDER));String[] labels=new String[list.size()];for(int j=0;j<list.size();j++)labels[j]=name(list.get(j));new AlertDialog.Builder(this).setTitle("Choose an app").setItems(labels,(d,j)->input.setText("open "+labels[j])).setNegativeButton("Cancel",null).show();}
 private void runCommand(){
 String raw=input.getText().toString().trim();
 if(raw.isEmpty()||raw.length()>300){status.setText("Enter 1–300 characters.");return;}
 TaskRoute route=TaskRoute.parse(raw);Intent action=null;
 if(route!=null){
   if(route.kind.equals("youtube"))action=new Intent(Intent.ACTION_VIEW,Uri.parse("https://www.youtube.com/results?search_query="+Uri.encode(route.query))).setPackage("com.google.android.youtube");
   else if(route.kind.equals("maps"))action=new Intent(Intent.ACTION_VIEW,Uri.parse("geo:0,0?q="+Uri.encode(route.query))).setPackage("com.google.android.apps.maps");
   else if(route.kind.equals("web"))action=new Intent(Intent.ACTION_VIEW,Uri.parse("https://www.google.com/search?q="+Uri.encode(route.query))).setPackage("com.android.chrome");
   else if(route.kind.equals("home"))action=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
   else if(route.kind.equals("open")){
     ArrayList<ResolveInfo> matches=new ArrayList<>();
     for(ResolveInfo r:apps())if(TaskRoute.allowed(r.activityInfo.packageName)&&name(r).equalsIgnoreCase(route.query))matches.add(r);
     if(matches.size()==1){ResolveInfo r=matches.get(0);action=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setClassName(r.activityInfo.packageName,r.activityInfo.name);}
   }
 }
 if(action==null){status.setText("Blocked or unsupported. Try an approved app or a supported search. No banking or payment actions.");return;}
 try{startActivity(action);status.setText("Intent launched; outcome unverified: "+raw);}catch(Exception e){status.setText("Approved target app unavailable. No alternative app was opened.");}
 }
}
