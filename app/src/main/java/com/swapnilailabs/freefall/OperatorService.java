package com.swapnilailabs.freefall;
import android.accessibilityservice.AccessibilityService;
import android.content.Intent;
import android.graphics.PixelFormat;
import android.os.*;
import android.view.*;
import android.view.accessibility.*;
import android.widget.*;
import java.util.*;
public final class OperatorService extends AccessibilityService {
 static OperatorService instance;private WindowManager wm;private LinearLayout panel;private TextView info;private final Handler h=new Handler(Looper.getMainLooper());private Runnable pending;private long until;private String token,target;private int window;
 @Override protected void onServiceConnected(){instance=this;wm=getSystemService(WindowManager.class);}
 @Override public void onAccessibilityEvent(AccessibilityEvent e){if(e==null||e.getPackageName()==null)return;String p=e.getPackageName().toString();if(OperatorRules.allowed(p))show();else hide();} // No passive UI content traversal.
 @Override public void onInterrupt(){cancel();hide();}
 @Override public void onDestroy(){cancel();hide();instance=null;super.onDestroy();}
 private void say(String s){if(info!=null)info.setText(s);}
 private void cancel(){if(pending!=null)h.removeCallbacks(pending);pending=null;until=0;token=null;target=null;window=-1;}
 private void show(){if(panel!=null)return;panel=new LinearLayout(this);panel.setOrientation(1);panel.setPadding(12,8,12,8);panel.setBackgroundColor(0xff14232e);info=new TextView(this);info.setTextColor(-1);info.setText("FREEFALL / Direct command");panel.addView(info);LinearLayout row=new LinearLayout(this);panel.addView(row);button(row,"Voice",()->entry(true));button(row,"Text",()->entry(false));button(row,"Stop",()->{cancel();disableSelf();});WindowManager.LayoutParams p=new WindowManager.LayoutParams((int)(270*getResources().getDisplayMetrics().density),-2,WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE|WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,PixelFormat.TRANSLUCENT);p.gravity=Gravity.BOTTOM|Gravity.END;p.y=100;try{wm.addView(panel,p);}catch(Exception e){panel=null;info=null;}}
 private void button(LinearLayout l,String s,Runnable r){Button b=new Button(this);b.setText(s);b.setAllCaps(false);b.setOnClickListener(v->r.run());l.addView(b,new LinearLayout.LayoutParams(0,-2,1));}
 private void hide(){if(panel!=null){try{wm.removeView(panel);}catch(Exception ignored){}panel=null;info=null;}}
 private String pkg(AccessibilityNodeInfo r){return r==null||r.getPackageName()==null?"":r.getPackageName().toString();}
 private void entry(boolean voice){cancel();AccessibilityNodeInfo r=getRootInActiveWindow();String p=pkg(r);if(!OperatorRules.allowed(p)){hide();return;}target=p;window=r.getWindowId();token=UUID.randomUUID().toString();until=SystemClock.elapsedRealtime()+45000;Intent i=new Intent(this,CommandActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP).putExtra("voice",voice).putExtra("token",token);try{startActivity(i);}catch(Exception e){cancel();say("Could not open command entry.");}}
 boolean stage(String raw,String supplied){if(token==null||!token.equals(supplied)||SystemClock.elapsedRealtime()>until||!OperatorRules.allowed(target)||window<0||OperatorRules.parse(raw)==null)return false;String p=target;int win=window;cancel();long end=SystemClock.elapsedRealtime()+3500;pending=new Runnable(){public void run(){AccessibilityNodeInfo root=getRootInActiveWindow();if(root!=null&&OperatorRules.sameTarget(p,win,pkg(root),root.getWindowId())){pending=null;show();try{say(execute(root,raw,p));}catch(Exception e){say("Action failed.");}return;}if(SystemClock.elapsedRealtime()<end)h.postDelayed(this,150);else{pending=null;}}};h.postDelayed(pending,350);return true;}
 private List<AccessibilityNodeInfo> nodes(AccessibilityNodeInfo r){List<AccessibilityNodeInfo> out=new ArrayList<>();ArrayDeque<AccessibilityNodeInfo> q=new ArrayDeque<>();q.add(r);while(!q.isEmpty()&&out.size()<400){AccessibilityNodeInfo n=q.remove();if(n.isPassword()||!pkg(r).equals(pkg(n)))continue;out.add(n);for(int i=0;i<n.getChildCount()&&q.size()<400;i++){AccessibilityNodeInfo c=n.getChild(i);if(c!=null)q.add(c);}}return out;}
 private String label(AccessibilityNodeInfo n){CharSequence s=n.getContentDescription();if(s==null||s.length()==0)s=n.getText();return s==null?"":s.toString();}
 private String result(boolean ok){return ok?"Android accepted command.":"Control did not accept action.";}
 private String execute(AccessibilityNodeInfo root,String raw,String p){String cmd=OperatorRules.parse(raw);if(cmd==null||!p.equals(pkg(root))||!OperatorRules.allowed(p))return "Blocked.";if(cmd.equals("back")||cmd.equals("go back"))return result(performGlobalAction(GLOBAL_ACTION_BACK));
 List<AccessibilityNodeInfo> ns=nodes(root);
 if(cmd.equals("inspect controls")){LinkedHashSet<String> found=new LinkedHashSet<>();for(AccessibilityNodeInfo n:ns)if(n.isVisibleToUser()&&OperatorRules.safeButton(label(n)))found.add(label(n));return found.isEmpty()?"No supported controls exposed.":String.join(" • ",found);}
 if(cmd.startsWith("tap ")){String target=cmd.substring(4);List<AccessibilityNodeInfo> hits=new ArrayList<>();for(AccessibilityNodeInfo n:ns)if(p.equals(pkg(n))&&n.isVisibleToUser()&&n.isEnabled()&&n.isClickable()&&OperatorRules.norm(label(n)).equals(target))hits.add(n);return hits.size()==1?result(hits.get(0).performAction(AccessibilityNodeInfo.ACTION_CLICK)):"No unique matching clickable control.";}
 if(cmd.equals("query")){AccessibilityNodeInfo n=root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);if(n==null||!p.equals(pkg(n))||!n.isEditable()||n.isPassword()||!n.isVisibleToUser()||!n.isEnabled()||!OperatorRules.queryField(n.getViewIdResourceName(),String.valueOf(n.getHintText())))return "Focus a visible search field first.";String s=raw.trim();String query=s.substring(s.toLowerCase(Locale.ROOT).startsWith("search for ")?11:12);Bundle b=new Bundle();b.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,query);return result(n.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT,b));}
 if(cmd.startsWith("scroll ")){List<AccessibilityNodeInfo> hits=new ArrayList<>();for(AccessibilityNodeInfo n:ns)if(p.equals(pkg(n))&&n.isVisibleToUser()&&n.isEnabled()&&n.isScrollable())hits.add(n);return hits.size()==1?result(hits.get(0).performAction(cmd.endsWith("down")?AccessibilityNodeInfo.ACTION_SCROLL_FORWARD:AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)):"No unique scroll region.";}
 return "Blocked.";
 }
}