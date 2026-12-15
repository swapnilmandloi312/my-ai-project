package com.swapnilailabs.freefall;
import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.os.Bundle;
import android.provider.Settings;
import android.speech.RecognizerIntent;
import android.view.View;
import android.widget.*;
import java.util.ArrayList;
public final class MainActivity extends Activity {
    private EditText input; private TextView status;
    @Override public void onCreate(Bundle state){ super.onCreate(state); LinearLayout body=new LinearLayout(this); body.setOrientation(1); body.setPadding(dp(24),dp(28),dp(24),dp(24)); body.setBackgroundColor(Color.rgb(13,17,23)); ScrollView scroll=new ScrollView(this); scroll.setClipToPadding(false); scroll.setFitsSystemWindows(true); scroll.addView(body); setContentView(scroll);
        TextView brand=label("SWAPNIL AI LABS / EXPERIMENT 01",13,0xff00f5d4); body.addView(brand); body.addView(label("FREEFALL\nAndroid",38,Color.WHITE)); body.addView(label("Your voice. Your phone. Your approval.",16,0xffa9b8c9));
        status=label("",14,0xff00f5d4); body.addView(status);
        button(body,"Enable accessibility controls",v->startActivity(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)));
        body.addView(label("Freefall can read exposed UI labels when requested. It does not capture video, store screen data, or send it to an AI API. Your selected Android speech provider may process your voice remotely.",14,0xffa9b8c9));
        input=new EditText(this); input.setTextColor(Color.WHITE); input.setHintTextColor(0xff8796a8); input.setHint("e.g. open Chrome"); input.setSingleLine(false); input.setMaxLines(3); body.addView(input);
        button(body,"Speak command",v->voice()); button(body,"Review on floating panel",v->submit());
        button(body,"Show floating controls",v->{ControlService s=ControlService.instance; if(s==null){status.setText("Enable the service first.");return;} s.showPanel(); finish();});
        body.addView(label("COMMANDS\nopen Chrome • tap Search • type hello\nscroll down • scroll up • back • home\ninspect screen\n\nFor tap/type/scroll/inspect: open the target app first, then use COMMAND on the floating panel.",15,0xffa9b8c9));
        if(getIntent().getBooleanExtra("voice",false)) voice();
    }
    @Override protected void onResume(){super.onResume(); if(status!=null)status.setText(ControlService.instance==null?"SERVICE OFF":"SERVICE CONNECTED");}
    private void voice(){try{Intent i=new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);i.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);i.putExtra(RecognizerIntent.EXTRA_LANGUAGE,"en-IN");i.putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE,true); startActivityForResult(i,7);}catch(Exception e){status.setText("Speech provider unavailable. Type a command.");}}
    @Override protected void onActivityResult(int req,int res,Intent data){super.onActivityResult(req,res,data);if(req==7 && res==RESULT_OK && data!=null){ArrayList<String> a=data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);if(a!=null&&!a.isEmpty())input.setText(a.get(0));}}
    private void submit(){ControlService s=ControlService.instance;if(s==null){status.setText("Enable the service first.");return;}try{Command c=Command.parse(input.getText().toString());s.stage(c,getIntent().getStringExtra("targetPackage"),getIntent().getIntExtra("targetWindow",-1));input.setText("");finish();}catch(IllegalArgumentException e){status.setText(e.getMessage());}}
    private int dp(int v){return (int)(v*getResources().getDisplayMetrics().density+.5f);}
    private TextView label(String s,int size,int color){TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(color);t.setPadding(0,dp(8),0,dp(8));return t;}
    private void button(LinearLayout l,String s,View.OnClickListener click){Button b=new Button(this);b.setText(s);b.setAllCaps(false);b.setOnClickListener(click);l.addView(b);}
}
