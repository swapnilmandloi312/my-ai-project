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
 private EditText input; private TextView status;
 @Override public void onCreate(Bundle state){
 super.onCreate(state);
 ScrollView sc=new ScrollView(this);sc.setFitsSystemWindows(true);
 LinearLayout body=new LinearLayout(this);body.setOrientation(1);body.setPadding(dp(24),dp(32),dp(24),dp(24));body.setBackgroundColor(0xff0d1117);sc.addView(body);setContentView(sc);
 body.addView(label("SWAPNIL AI LABS / EXPERIMENT 01",13,0xff00f5d4));
 body.addView(label("FREEFALL\nVision",42,0xffffffff));body.addView(label("Voice commands. Explicit approval.",18,0xffa9b8c9));
 button(body,"Open screen assistant",v->startActivity(new Intent(this,VisionActivity.class)));body.addView(label("Screen assistant uses explicit sharing consent. No accessibility service or overlay. Android speech may use the network.",14,0xffa9b8c9));
 input=new EditText(this);input.setHint("Open Chrome");input.setHintTextColor(0xff8796a8);input.setTextColor(0xffffffff);input.setMaxLines(3);body.addView(input);
 button(body,"Speak command",v->voice());button(body,"Keyboard microphone / type",v->keyboard());button(body,"Review command",v->review());button(body,"Choose installed app",v->choose());
 status=label("READY",14,0xff00f5d4);body.addView(status);
 body.addView(label("TRY THESE\nOpen Chrome\nOpen YouTube\nSearch Android automation\nMap Pune railway station\nDraft message Hello there\nGo home",16,0xffa9b8c9));
 body.addView(label("Direct commands use approved Android intents. Screen assistant can provide AI guidance, not autonomous taps or typing.",14,0xffa9b8c9));
 }
 private int dp(int n){return (int)(n*getResources().getDisplayMetrics().density+.5f);}
 private TextView label(String s,int size,int color){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(color);t.setPadding(0,dp(8),0,dp(8));return t;}
 private void button(LinearLayout l,String s,View.OnClickListener f){Button b=new Button(this);b.setText(s);b.setAllCaps(false);b.setOnClickListener(f);l.addView(b);}
 private void voice(){try{Intent i=new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);i.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);i.putExtra(RecognizerIntent.EXTRA_PROMPT,"Say a Freefall command");startActivityForResult(i,7);}catch(Exception e){status.setText("Speech provider unavailable. Use keyboard microphone or type.");keyboard();}}
 @Override protected void onActivityResult(int req,int res,Intent data){super.onActivityResult(req,res,data);if(req!=7)return;if(res==RESULT_OK&&data!=null){ArrayList<String> list=data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);if(list!=null&&!list.isEmpty()){input.setText(list.get(0));status.setText("Voice received. Review before executing.");return;}}status.setText("No speech result. Try keyboard microphone or type.");keyboard();}
 private void keyboard(){input.requestFocus();input.post(()->{android.view.inputmethod.InputMethodManager imm=getSystemService(android.view.inputmethod.InputMethodManager.class);if(imm!=null)imm.showSoftInput(input,android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT);});}
 private List<ResolveInfo> apps(){return getPackageManager().queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER),0);}
 private String name(ResolveInfo r){return r.loadLabel(getPackageManager()).toString();}
 private void choose(){List<ResolveInfo> list=new ArrayList<>(apps());list.sort(Comparator.comparing(this::name,String.CASE_INSENSITIVE_ORDER));String[] labels=new String[list.size()];for(int j=0;j<list.size();j++)labels[j]=name(list.get(j));new AlertDialog.Builder(this).setTitle("Choose an app").setItems(labels,(d,j)->input.setText("open "+labels[j])).setNegativeButton("Cancel",null).show();}
 private void review(){String raw=input.getText().toString().trim();if(raw.isEmpty()||raw.length()>300){status.setText("Enter 1–300 characters.");return;}String low=raw.toLowerCase(Locale.ROOT);Intent action=null;String desc=raw;
 if(low.startsWith("open ")){String target=raw.substring(5).trim();List<ResolveInfo> matches=new ArrayList<>();for(ResolveInfo r:apps())if(name(r).equalsIgnoreCase(target))matches.add(r);if(matches.size()!=1){status.setText("Choose an exact installed app name.");return;}ResolveInfo r=matches.get(0);action=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setClassName(r.activityInfo.packageName,r.activityInfo.name);}
 else if(low.startsWith("search ")&&raw.length()>7){action=new Intent(Intent.ACTION_VIEW,Uri.parse("https://www.google.com/search?q="+Uri.encode(raw.substring(7))));}
 else if(low.startsWith("map ")&&raw.length()>4){action=new Intent(Intent.ACTION_VIEW,Uri.parse("geo:0,0?q="+Uri.encode(raw.substring(4))));}
 else if(low.startsWith("draft message ")&&raw.length()>14){action=Intent.createChooser(new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT,raw.substring(14)),"Choose where to draft");desc="Share draft text (you choose recipient and send): "+raw.substring(14);}
 else if(low.equals("go home")||low.equals("home")){action=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);}
 if(action==null){status.setText("Unsupported in Lite. Try open, search, map, draft message or home.");return;}
 final Intent approved=action;new AlertDialog.Builder(this).setTitle("Approve action").setMessage(desc).setNegativeButton("Cancel",(d,w)->status.setText("Cancelled")).setPositiveButton("Approve",(d,w)->{try{startActivity(approved);status.setText("Intent launched.");}catch(Exception e){status.setText("No compatible app available.");}}).show();
 }
}