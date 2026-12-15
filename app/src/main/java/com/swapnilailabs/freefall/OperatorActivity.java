package com.swapnilailabs.freefall;
import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.provider.Settings;
import android.widget.*;
public final class OperatorActivity extends Activity{
 @Override public void onCreate(Bundle b){super.onCreate(b);LinearLayout l=new LinearLayout(this);l.setOrientation(1);l.setPadding(40,55,40,40);l.setBackgroundColor(0xff0d1117);setContentView(l);TextView t=new TextView(this);t.setText("SWAPNIL AI LABS\nFREEFALL OPERATOR");t.setTextSize(25);t.setTextColor(0xff00f5d4);l.addView(t);
 TextView detail=new TextView(this);detail.setTextColor(-1);detail.setText("Research build for approved testing. Only YouTube, Maps, Spotify, Calculator and Clock. No banking, browser or messaging. One explicit command per request. Accessibility can access sensitive UI; this build only reads approved apps for a requested command. Keep Android protections enabled.");l.addView(detail);
 CheckBox consent=new CheckBox(this);consent.setText("I understand and want to enable this limited service.");consent.setTextColor(-1);l.addView(consent);
 Button enable=new Button(this);enable.setText("Accessibility settings");enable.setEnabled(false);consent.setOnCheckedChangeListener((v,on)->enable.setEnabled(on));enable.setOnClickListener(v->startActivity(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)));l.addView(enable);
 Button stop=new Button(this);stop.setText("Stop service");stop.setOnClickListener(v->{if(OperatorService.instance!=null)OperatorService.instance.disableSelf();});l.addView(stop);
 TextView guide=new TextView(this);guide.setTextColor(-1);guide.setText("Open YouTube manually, then use the floating Voice or Text controls. Try: tap Search, search for Varun Maya (fills focused field), scroll down, tap Play, back. If blocked by Android, do not bypass security. Use an emulator or official review.");l.addView(guide);
 }
}