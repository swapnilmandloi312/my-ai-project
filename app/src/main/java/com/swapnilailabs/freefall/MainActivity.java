package com.swapnilailabs.freefall;
import android.app.*;
import android.content.*;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Bundle;
import android.speech.RecognizerIntent;
import android.view.*;
import android.view.inputmethod.*;
import android.widget.*;
import java.util.*;
public final class MainActivity extends Activity {
 private StudioUI ui;private LinearLayout shell,body,nav;private EditText input;private TextView status;private CheckBox direct;
 private String draft="",lastState="READY",lastDetail="Say a command to begin.";private int tab=0;private boolean voicePending;
 private final ArrayList<Receipt> receipts=new ArrayList<>();
 private static class Receipt {final String state,detail,time;Receipt(String s,String d){state=s;detail=d;time=new java.text.SimpleDateFormat("HH:mm",Locale.getDefault()).format(new Date());}}
 @Override public void onCreate(Bundle b){super.onCreate(b);ui=new StudioUI(this);shell=ui.col();shell.setBackgroundColor(StudioUI.BG);setContentView(shell);ui.insets(shell);
 if(b!=null){draft=b.getString("draft","");lastState=b.getString("state","READY");lastDetail=b.getString("detail","Say a command to begin.");}
 show(0);}
 @Override protected void onSaveInstanceState(Bundle b){saveDraft();b.putString("draft",draft);b.putString("state",lastState);b.putString("detail",lastDetail);super.onSaveInstanceState(b);}
 private boolean directMode(){return getPreferences(MODE_PRIVATE).getBoolean("direct",false);}
 private void saveDraft(){if(input!=null)draft=input.getText().toString();}
 private void show(int screen){saveDraft();input=null;status=null;direct=null;tab=screen;shell.removeAllViews();
 LinearLayout header=ui.row();header.setPadding(ui.dp(20),ui.dp(12),ui.dp(20),ui.dp(6));TextView brand=ui.text("SWAPNIL AI LABS",11,StudioUI.TEAL,true);brand.setLetterSpacing(.12f);header.addView(brand,new LinearLayout.LayoutParams(0,-2,1));header.addView(ui.pill("0.5.1  /  LAB",StudioUI.MUTED));shell.addView(header);
 ScrollView sc=new ScrollView(this);sc.setFillViewport(true);sc.setClipToPadding(false);body=ui.col();body.setPadding(ui.dp(20),ui.dp(8),ui.dp(20),ui.dp(18));sc.addView(body,new ScrollView.LayoutParams(-1,-2));shell.addView(sc,new LinearLayout.LayoutParams(-1,0,1));
 if(screen==0)home();else if(screen==1)activity();else settings();
 nav=ui.row();nav.setPadding(ui.dp(12),ui.dp(8),ui.dp(12),ui.dp(10));nav.setBackground(ui.bg(StudioUI.SURFACE,0,StudioUI.BORDER));navItem("Home",0,()->show(0));navItem("Apps",-1,()->{saveDraft();startActivity(new Intent(this,InventoryActivity.class));});navItem("Activity",1,()->show(1));navItem("Settings",2,()->show(2));shell.addView(nav);}
 private void navItem(String name,int i,Runnable r){TextView t=ui.text(name,13,tab==i?StudioUI.TEAL:StudioUI.MUTED,true);t.setGravity(Gravity.CENTER);t.setMinHeight(ui.dp(48));t.setBackground(ui.ripple(tab==i?StudioUI.SURFACE2:StudioUI.SURFACE,13,0));t.setOnClickListener(v->r.run());t.setFocusable(true);nav.addView(t,new LinearLayout.LayoutParams(0,-2,1));}
 private void heading(String s,String sub){ui.add(body,ui.text(s,32,StudioUI.TEXT,true),0);ui.add(body,ui.text(sub,14,StudioUI.MUTED,false),3);}
 private void home(){
 heading("Freefall","Your mobile command center.");
 LinearLayout hero=ui.card();ui.add(body,hero,14);LinearLayout badge=ui.row();badge.addView(ui.pill("VOICE FIRST",StudioUI.TEAL));TextView local=ui.text("On-device routing",11,StudioUI.MUTED,false);local.setGravity(Gravity.END);badge.addView(local,new LinearLayout.LayoutParams(0,-2,1));hero.addView(badge);
 StudioUI.Orb orb=new StudioUI.Orb(this);LinearLayout.LayoutParams op=new LinearLayout.LayoutParams(ui.dp(150),ui.dp(150));op.gravity=Gravity.CENTER;op.topMargin=ui.dp(2);hero.addView(orb,op);orb.setOnClickListener(v->voice());
 TextView title=ui.text("Tap to speak",21,StudioUI.TEXT,true);title.setGravity(Gravity.CENTER);hero.addView(title);TextView sub=ui.text("One request. Supported actions.",12,StudioUI.MUTED,false);sub.setGravity(Gravity.CENTER);hero.addView(sub);
 ui.gap(hero,12);input=new EditText(this);input.setTextColor(StudioUI.TEXT);input.setHintTextColor(StudioUI.MUTED);input.setTextSize(15);input.setHint("Or type what you want to do…");input.setText(draft);input.setMinHeight(ui.dp(58));input.setMaxLines(4);input.setInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES|android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE);input.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(300)});input.setBackground(ui.bg(StudioUI.BG,15,StudioUI.BORDER));input.setPadding(ui.dp(13),ui.dp(12),ui.dp(13),ui.dp(12));hero.addView(input,new LinearLayout.LayoutParams(-1,-2));
 LinearLayout actions=ui.row();ui.add(hero,actions,10);ui.pair(actions,ui.button("Run command",true,()->runCommand()),ui.button("Keyboard / mic",false,()->keyboard()));
 direct=new CheckBox(this);direct.setText("Direct voice mode");direct.setTextColor(StudioUI.TEXT);direct.setButtonTintList(android.content.res.ColorStateList.valueOf(StudioUI.TEAL));direct.setChecked(directMode());direct.setOnCheckedChangeListener((v,on)->getPreferences(MODE_PRIVATE).edit().putBoolean("direct",on).apply());ui.add(hero,direct,6);
 ui.add(hero,ui.text("If enabled, recognized supported commands run without a second tap. Financial apps remain excluded from app launching.",12,StudioUI.MUTED,false),0);
 LinearLayout outcome=ui.card();ui.add(body,outcome,12);outcome.addView(ui.text("LAST TASK",11,StudioUI.MUTED,true));status=ui.text(lastState+"\n"+lastDetail,14,StudioUI.TEXT,false);ui.add(outcome,status,6);
 ui.add(body,ui.text("Explore capabilities",19,StudioUI.TEXT,true),18);LinearLayout tools=ui.row();ui.add(body,tools,8);ui.pair(tools,ui.button("App inventory",false,()->startActivity(new Intent(this,InventoryActivity.class))),ui.button("Screen assistant",false,()->startActivity(new Intent(this,VisionActivity.class))));
 ui.add(body,ui.text("Try a command",19,StudioUI.TEXT,true),18);example("Search YouTube","Open YouTube and search for Varun Maya");example("Find a place","Map Pune railway station");example("Search the web","Search Android automation");example("Launch music","Open Spotify");
 ui.add(body,ui.text("Search and launch are available on registered routes. Autonomous playback, arbitrary in-app control and general multi-step reasoning are not enabled.",12,StudioUI.MUTED,false),12);
 }
 private void example(String title,String command){LinearLayout r=ui.row();r.setPadding(ui.dp(12),ui.dp(12),ui.dp(12),ui.dp(12));r.setBackground(ui.ripple(StudioUI.SURFACE,14,StudioUI.BORDER));LinearLayout labels=ui.col();labels.addView(ui.text(title,14,StudioUI.TEXT,true));labels.addView(ui.text(command,12,StudioUI.MUTED,false));r.addView(labels,new LinearLayout.LayoutParams(0,-2,1));r.addView(ui.text("↗",18,StudioUI.TEAL,true));r.setFocusable(true);r.setOnClickListener(v->{input.setText(command);input.setSelection(input.length());input.requestFocus();});ui.add(body,r,8);}
 private void activity(){heading("Task activity","Session-only receipts. No command transcript history is saved.");if(receipts.isEmpty()){LinearLayout c=ui.card();c.addView(ui.text("No tasks yet",18,StudioUI.TEXT,true));ui.add(c,ui.text("Run a command to see its dispatch status here.",14,StudioUI.MUTED,false),5);ui.add(body,c,16);}else for(int i=receipts.size()-1;i>=0;i--){Receipt r=receipts.get(i);LinearLayout c=ui.card();LinearLayout top=ui.row();top.addView(ui.text(r.state,13,r.state.equals("DISPATCHED")?StudioUI.TEAL:StudioUI.AMBER,true),new LinearLayout.LayoutParams(0,-2,1));top.addView(ui.text(r.time,12,StudioUI.MUTED,false));c.addView(top);ui.add(c,ui.text(r.detail,14,StudioUI.TEXT,false),6);ui.add(body,c,10);}ui.add(body,ui.button("Clear session activity",false,()->{receipts.clear();show(1);}),16);}
 private void settings(){heading("Settings","Control voice and privacy.");LinearLayout c=ui.card();c.addView(ui.text("Speech language",17,StudioUI.TEXT,true));Spinner sp=new Spinner(this);String[] names={"Device default","English (India)","Hindi (India)"};ArrayAdapter<String> ad=new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,names);sp.setAdapter(ad);sp.setSelection(Math.max(0,Math.min(2,getPreferences(MODE_PRIVATE).getInt("language",0))));sp.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener(){public void onItemSelected(AdapterView<?> p,View v,int n,long id){getPreferences(MODE_PRIVATE).edit().putInt("language",n).apply();}public void onNothingSelected(AdapterView<?> p){}});ui.add(c,sp,8);
 ui.add(c,ui.text("Hinglish recognition depends on the installed speech provider. Existing routes accept supported command patterns, not arbitrary natural language.",13,StudioUI.MUTED,false),10);ui.add(body,c,16);
 LinearLayout privacy=ui.card();privacy.addView(ui.text("Security by default",17,StudioUI.TEXT,true));ui.add(privacy,ui.text("No accessibility service, background microphone or overlay. App discovery stays local. Screen guidance sends a selected image only after review and requires a separate API key. Android speech may use the network.",14,StudioUI.MUTED,false),8);ui.add(body,privacy,12);
 ui.add(body,ui.button("Reset direct voice mode",false,()->{getPreferences(MODE_PRIVATE).edit().putBoolean("direct",false).apply();Toast.makeText(this,"Direct mode disabled",Toast.LENGTH_SHORT).show();}),12);}
 private void report(String s,String d,boolean record){lastState=s;lastDetail=d;if(status!=null)status.setText(s+"\n"+d);if(record){receipts.add(new Receipt(s,d));if(receipts.size()>50)receipts.remove(0);}}
 private void voice(){if(voicePending)return;try{Intent i=new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM).putExtra(RecognizerIntent.EXTRA_PROMPT,"What should Freefall do?");int lang=getPreferences(MODE_PRIVATE).getInt("language",0);if(lang==1)i.putExtra(RecognizerIntent.EXTRA_LANGUAGE,"en-IN");if(lang==2)i.putExtra(RecognizerIntent.EXTRA_LANGUAGE,"hi-IN");voicePending=true;startActivityForResult(i,7);}catch(Exception e){voicePending=false;report("VOICE UNAVAILABLE","Use your keyboard microphone or type.",false);keyboard();}}
 @Override protected void onActivityResult(int req,int res,Intent data){super.onActivityResult(req,res,data);if(req!=7)return;voicePending=false;if(res==RESULT_OK&&data!=null){ArrayList<String> words=data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);if(words!=null&&!words.isEmpty()){draft=words.get(0);if(tab!=0){if(input!=null)input.setText(draft);show(0);}if(input!=null)input.setText(draft);if(directMode())runCommand();else report("VOICE RECEIVED","Tap Run command, or enable direct voice mode.",false);return;}}report("NO SPEECH RESULT","Use the keyboard microphone or type.",false);}
 private void keyboard(){if(input==null)return;input.requestFocus();input.post(()->{InputMethodManager m=getSystemService(InputMethodManager.class);if(m!=null)m.showSoftInput(input,InputMethodManager.SHOW_IMPLICIT);});}
 private List<ResolveInfo> apps(){return getPackageManager().queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER),0);}
 private void runCommand(){if(input==null)return;String raw=input.getText().toString().trim();draft=raw;if(raw.isEmpty()||raw.length()>300){report("INPUT NEEDED","Enter a command of 1–300 characters.",false);return;}
 TaskRoute route=TaskRoute.parse(raw);Intent action=null;String detail="";
 if(route!=null){
  switch(route.kind){
   case "youtube":action=new Intent(Intent.ACTION_VIEW,Uri.parse("https://www.youtube.com/results?search_query="+Uri.encode(route.query))).setPackage("com.google.android.youtube");detail="YouTube search request";break;
   case "maps":action=new Intent(Intent.ACTION_VIEW,Uri.parse("geo:0,0?q="+Uri.encode(route.query))).setPackage("com.google.android.apps.maps");detail="Maps search request";break;
   case "web":action=new Intent(Intent.ACTION_VIEW,Uri.parse("https://www.google.com/search?q="+Uri.encode(route.query))).setPackage("com.android.chrome");detail="Browser search request";break;
   case "home":action=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);detail="Home navigation request";break;
   case "open":ArrayList<ResolveInfo> hits=new ArrayList<>();for(ResolveInfo r:apps())if(r.activityInfo!=null&&TaskRoute.allowed(r.activityInfo.packageName)&&r.loadLabel(getPackageManager()).toString().equalsIgnoreCase(route.query))hits.add(r);if(hits.size()==1){ResolveInfo r=hits.get(0);action=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setClassName(r.activityInfo.packageName,r.activityInfo.name);detail="Launch "+r.loadLabel(getPackageManager());}break;
   default:break;
  }}
 if(action==null){report("NOT SUPPORTED","No registered safe route for this request. Discover apps or use screen guidance; no action was taken.",true);return;}
 try{startActivity(action);report("DISPATCHED",detail+" — Android accepted intent; outcome not independently verified.",true);}catch(Exception e){report("FAILED","Target unavailable. No fallback application opened.",true);}
 }
}