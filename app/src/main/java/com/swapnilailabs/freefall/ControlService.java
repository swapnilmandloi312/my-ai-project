package com.swapnilailabs.freefall;
import android.accessibilityservice.AccessibilityService;
import android.content.Intent;
import android.content.pm.ResolveInfo;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.*;
import java.util.*;
public final class ControlService extends AccessibilityService {
    static ControlService instance;
    private WindowManager wm; private LinearLayout panel; private TextView details; private Button approve, cancel;
    private Command pending; private String targetPackage; private int targetWindow; private long deadline;
    private final Handler handler=new Handler(Looper.getMainLooper());
    private final Runnable expire=()->{if(pending!=null)clear("Command expired. Nothing executed.");};
    @Override protected void onServiceConnected(){super.onServiceConnected();instance=this;wm=getSystemService(WindowManager.class);showPanel();}
    @Override public void onAccessibilityEvent(AccessibilityEvent event){} // No passive harvesting.
    @Override public void onInterrupt(){clear("Interrupted.");}
    @Override public void onDestroy(){handler.removeCallbacksAndMessages(null);pending=null;removePanel();if(instance==this)instance=null;super.onDestroy();}
    void showPanel(){if(panel!=null)return; panel=new LinearLayout(this);panel.setOrientation(1);panel.setPadding(dp(10),dp(8),dp(10),dp(8));GradientDrawable bg=new GradientDrawable();bg.setColor(0xff101923);bg.setCornerRadius(dp(16));bg.setStroke(dp(1),0xff00bda8);panel.setBackground(bg);
        TextView title=new TextView(this);title.setText("FREEFALL  /  SAL");title.setTextColor(0xff00f5d4);title.setTextSize(12);panel.addView(title);
        details=new TextView(this);details.setTextColor(Color.WHITE);details.setTextSize(13);details.setMaxLines(7);details.setText("Ready. Open an app, then command.");panel.addView(details);
        LinearLayout row=new LinearLayout(this);panel.addView(row);button(row,"Command",v->openCommand(false));button(row,"Voice",v->openCommand(true));
        LinearLayout row2=new LinearLayout(this);panel.addView(row2);approve=button(row2,"Approve",v->execute());cancel=button(row2,"Cancel",v->clear("Cancelled."));
        LinearLayout row3=new LinearLayout(this);panel.addView(row3);button(row3,"Hide",v->{clear("");removePanel();});button(row3,"Stop",v->{clear("");disableSelf();});setApproval(false);
        WindowManager.LayoutParams lp=new WindowManager.LayoutParams(dp(270),WindowManager.LayoutParams.WRAP_CONTENT,WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE|WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,PixelFormat.TRANSLUCENT);lp.gravity=Gravity.BOTTOM|Gravity.END;lp.x=dp(12);lp.y=dp(60);try{wm.addView(panel,lp);}catch(RuntimeException e){panel=null;}}
    private int dp(int v){return (int)(v*getResources().getDisplayMetrics().density+.5f);}
    private Button button(LinearLayout row,String s,View.OnClickListener click){Button b=new Button(this);b.setText(s);b.setTextSize(11);b.setAllCaps(false);b.setOnClickListener(click);row.addView(b,new LinearLayout.LayoutParams(0,dp(48),1));return b;}
    private void removePanel(){if(panel!=null){try{wm.removeView(panel);}catch(Exception ignored){}panel=null;details=null;approve=null;cancel=null;}}
    private void setApproval(boolean enabled){if(approve!=null)approve.setEnabled(enabled);if(cancel!=null)cancel.setEnabled(enabled);}
    private void say(String text){if(details!=null)details.setText(text);}
    private void clear(String message){pending=null;targetPackage=null;targetWindow=-1;handler.removeCallbacks(expire);setApproval(false);say(message);}
    private void openCommand(boolean voice){clear("Entering command…");AccessibilityNodeInfo root=getRootInActiveWindow();String pkg=root==null||root.getPackageName()==null?null:root.getPackageName().toString();int window=root==null?-1:root.getWindowId();Intent i=new Intent(this,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP);i.putExtra("targetPackage",pkg);i.putExtra("targetWindow",window);i.putExtra("voice",voice);try{startActivity(i);}catch(Exception e){say("Open Freefall from the launcher instead.");}}
    void stage(Command c,String pkg,int window){clear("");showPanel();if(panel==null)throw new IllegalArgumentException("Unable to show approval panel.");if(c.isScreenBound()&&(pkg==null||window<0||pkg.equals(getPackageName())))throw new IllegalArgumentException("Open the target app first, then use the floating Command button.");pending=c;targetPackage=pkg;targetWindow=window;deadline=SystemClock.elapsedRealtime()+30000;setApproval(true);say("Review: "+c.description()+"\n"+(c.isScreenBound()?"Target: "+pkg+"\n":"")+"Approve within 30 seconds.");handler.postDelayed(expire,30000);}
    private void execute(){Command c=pending;String pkg=targetPackage;int window=targetWindow;long limit=deadline;if(c==null)return;clear("Executing approved command…");if(SystemClock.elapsedRealtime()>limit){say("Expired.");return;}try{switch(c.kind){case OPEN:say(openApp(c.argument));return;case BACK:say(result(performGlobalAction(GLOBAL_ACTION_BACK)));return;case HOME:say(result(performGlobalAction(GLOBAL_ACTION_HOME)));return;default:break;}
        AccessibilityNodeInfo root=getRootInActiveWindow();if(root==null||root.getPackageName()==null||!pkg.equals(root.getPackageName().toString())||window!=root.getWindowId()){say("Target screen changed. Re-enter command.");return;}
        switch(c.kind){case INSPECT:say(inspect(root));break;case TAP:say(tap(root,c.argument));break;case TYPE:say(type(root,c.argument));break;case UP:case DOWN:say(scroll(root,c.kind==Command.Kind.DOWN));break;default:break;}
    }catch(Exception e){say("Action failed. Nothing else will run.");}}
    private String result(boolean ok){return ok?"Action accepted by Android.":"Action not supported on this screen.";}
    private String openApp(String label){Intent main=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);ArrayList<ResolveInfo> matches=new ArrayList<>();for(ResolveInfo r:getPackageManager().queryIntentActivities(main,0)){if(r.loadLabel(getPackageManager()).toString().equalsIgnoreCase(label))matches.add(r);}if(matches.size()!=1)return matches.isEmpty()?"No installed app matches that exact name.":"Multiple apps match. Open manually.";ResolveInfo r=matches.get(0);Intent i=new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setClassName(r.activityInfo.packageName,r.activityInfo.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);startActivity(i);return "Opened "+label;}
    private List<AccessibilityNodeInfo> nodes(AccessibilityNodeInfo root){ArrayList<AccessibilityNodeInfo> out=new ArrayList<>();ArrayDeque<AccessibilityNodeInfo> q=new ArrayDeque<>();q.add(root);while(!q.isEmpty()&&out.size()<500){AccessibilityNodeInfo n=q.remove();out.add(n);if(n.isPassword())continue;for(int i=0;i<n.getChildCount()&&q.size()<500;i++){AccessibilityNodeInfo child=n.getChild(i);if(child!=null)q.add(child);}}return out;}
    private String label(AccessibilityNodeInfo n){if(n.isPassword()||n.isEditable())return "";CharSequence t=n.getText();if(t==null||t.length()==0)t=n.getContentDescription();return t==null?"":t.toString().trim();}
    private String inspect(AccessibilityNodeInfo root){LinkedHashSet<String> labels=new LinkedHashSet<>();for(AccessibilityNodeInfo n:nodes(root)){String s=label(n);if(n.isVisibleToUser()&&!s.isEmpty())labels.add(s.substring(0,Math.min(48,s.length())));if(labels.size()>=6)break;}return labels.isEmpty()?"No visible accessibility labels.":"Visible labels (up to 6):\n"+String.join(" • ",labels);}
    private boolean sensitive(String s){return s.toLowerCase(Locale.ROOT).matches(".*\\b(send|pay|purchase|buy|delete|transfer|confirm|submit|install|allow|authorize|password|otp|checkout|permission|sign in|log in|agree)\\b.*");}
    private String tap(AccessibilityNodeInfo root,String arg){if(sensitive(arg))return "Use the app manually for sensitive actions.";ArrayList<AccessibilityNodeInfo> matches=new ArrayList<>();for(AccessibilityNodeInfo n:nodes(root)){if(n.isVisibleToUser()&&!n.isPassword()&&label(n).equalsIgnoreCase(arg)){AccessibilityNodeInfo p=n;for(int k=0;k<5&&p!=null;k++,p=p.getParent()){if(sensitive(label(p)))break;if(p.isClickable()&&p.isEnabled()){if(!matches.contains(p))matches.add(p);break;}}}}if(matches.size()!=1)return matches.isEmpty()?"No unique clickable label found.":"Multiple matching controls; tap manually.";return result(matches.get(0).performAction(AccessibilityNodeInfo.ACTION_CLICK));}
    private String type(AccessibilityNodeInfo root,String arg){AccessibilityNodeInfo n=root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT);if(n==null||!n.isEditable()||n.isPassword()||!n.isEnabled()||!n.isVisibleToUser())return "Focus a non-password text field first.";int variation=n.getInputType()&android.text.InputType.TYPE_MASK_VARIATION;if(variation==android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD||variation==android.text.InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD||variation==android.text.InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD||((n.getInputType()&android.text.InputType.TYPE_MASK_CLASS)==android.text.InputType.TYPE_CLASS_NUMBER&&variation==android.text.InputType.TYPE_NUMBER_VARIATION_PASSWORD))return "Protected input. Type manually.";Bundle b=new Bundle();b.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,arg);return result(n.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT,b));}
    private String scroll(AccessibilityNodeInfo root,boolean down){ArrayList<AccessibilityNodeInfo> candidates=new ArrayList<>();for(AccessibilityNodeInfo n:nodes(root))if(n.isVisibleToUser()&&n.isScrollable()&&n.isEnabled())candidates.add(n);if(candidates.size()!=1)return "No unique scrollable region. Scroll manually.";return result(candidates.get(0).performAction(down?AccessibilityNodeInfo.ACTION_SCROLL_FORWARD:AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD));}
}
