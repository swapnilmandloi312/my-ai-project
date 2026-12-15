package com.swapnilailabs.freefall;
import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.speech.RecognizerIntent;
import android.widget.*;
import java.util.*;
public final class CommandActivity extends Activity{
 private EditText input;private TextView status;
 @Override public void onCreate(Bundle b){super.onCreate(b);LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(40,50,40,40);l.setBackgroundColor(0xff0d1117);setContentView(l);status=new TextView(this);status.setTextColor(-1);status.setText("Speak or enter one command for the current approved app.");l.addView(status);
 input=new EditText(this);input.setHint("scroll down");input.setTextColor(-1);l.addView(input);
 Button voice=new Button(this);voice.setText("Speak command");voice.setOnClickListener(v->voice());l.addView(voice);
 Button run=new Button(this);run.setText("Run");run.setOnClickListener(v->submit(input.getText().toString()));l.addView(run);
 Button cancel=new Button(this);cancel.setText("Cancel");cancel.setOnClickListener(v->finish());l.addView(cancel);
 if(b==null&&getIntent().getBooleanExtra("voice",false))voice();}
 private void voice(){try{startActivityForResult(new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM),9);}catch(Exception e){status.setText("Speech unavailable. Use keyboard microphone or type.");}}
 @Override protected void onActivityResult(int r,int c,Intent i){super.onActivityResult(r,c,i);if(r==9&&c==RESULT_OK&&i!=null){ArrayList<String> x=i.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);if(x!=null&&!x.isEmpty()){input.setText(x.get(0));submit(x.get(0));}}}
 private void submit(String s){OperatorService svc=OperatorService.instance;if(svc==null||OperatorRules.parse(s)==null){status.setText("Unsupported command. Try tap Search, scroll down, back, or search for a topic.");return;}if(svc.stage(s,getIntent().getStringExtra("token")))finish();else status.setText("Target expired. Return to app and reopen controls.");}
}