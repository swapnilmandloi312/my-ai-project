package com.swapnilailabs.freefall;
import android.app.Activity;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.os.Build;
import android.view.*;
import android.widget.*;
final class StudioUI {
 static final int BG=0xff080D15, SURFACE=0xff101927, SURFACE2=0xff162233, BORDER=0xff26374A, TEXT=0xffF2F6FB, MUTED=0xffA6B5C8, TEAL=0xff54F2D3, INK=0xff05251F, AMBER=0xffF5CA84;
 final Activity a;StudioUI(Activity a){this.a=a;}
 int dp(float n){return (int)(n*a.getResources().getDisplayMetrics().density+.5f);}
 GradientDrawable bg(int color,int radius,int stroke){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));if(stroke!=0)d.setStroke(dp(1),stroke);return d;}
 Drawable ripple(int color,int radius,int stroke){return new RippleDrawable(ColorStateList.valueOf(0x3054F2D3),bg(color,radius,stroke),bg(0xffffffff,radius,0));}
 TextView text(String s,int size,int color,boolean bold){TextView t=new TextView(a);t.setText(s);t.setTextColor(color);t.setTextSize(size);t.setFontFeatureSettings("kern");t.setIncludeFontPadding(true);t.setLineSpacing(dp(2),1f);if(bold)t.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));return t;}
 LinearLayout col(){LinearLayout l=new LinearLayout(a);l.setOrientation(LinearLayout.VERTICAL);return l;}
 LinearLayout row(){LinearLayout l=new LinearLayout(a);l.setOrientation(LinearLayout.HORIZONTAL);l.setGravity(Gravity.CENTER_VERTICAL);return l;}
 void gap(LinearLayout l,int n){View v=new View(a);l.addView(v,new LinearLayout.LayoutParams(1,dp(n)));}
 void add(LinearLayout l,View v,int top){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(top);l.addView(v,p);}
 LinearLayout card(){LinearLayout l=col();l.setPadding(dp(16),dp(16),dp(16),dp(16));l.setBackground(bg(SURFACE,22,BORDER));return l;}
 Button button(String s,boolean primary,Runnable click){Button b=new Button(a);b.setAllCaps(false);b.setText(s);b.setTextSize(14);b.setTextColor(primary?INK:TEXT);b.setTypeface(Typeface.create("sans-serif-medium",0));b.setMinHeight(dp(52));b.setMinimumHeight(dp(52));b.setPadding(dp(12),dp(10),dp(12),dp(10));b.setBackground(ripple(primary?TEAL:SURFACE2,15,primary?0:BORDER));b.setStateListAnimator(null);b.setOnClickListener(v->click.run());return b;}
 TextView pill(String s,int c){TextView t=text(s,11,c,true);t.setPadding(dp(10),dp(6),dp(10),dp(6));t.setBackground(bg(SURFACE2,12,0));return t;}
 void pair(LinearLayout row,View left,View right){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,-2,1);p.rightMargin=dp(8);row.addView(left,p);row.addView(right,new LinearLayout.LayoutParams(0,-2,1));}
 void insets(View root){root.setOnApplyWindowInsetsListener((v,i)->{int left,top,right,bottom;if(Build.VERSION.SDK_INT>=30){android.graphics.Insets s=i.getInsets(android.view.WindowInsets.Type.systemBars()|android.view.WindowInsets.Type.displayCutout()|android.view.WindowInsets.Type.ime());left=s.left;top=s.top;right=s.right;bottom=s.bottom;}else{left=i.getSystemWindowInsetLeft();top=i.getSystemWindowInsetTop();right=i.getSystemWindowInsetRight();bottom=i.getSystemWindowInsetBottom();}v.setPadding(left,top,right,bottom);return i;});root.requestApplyInsets();}
 static final class Orb extends View {
  final Paint p=new Paint(3);final int[] wave={9,18,30,43,26,51,34,20,40,26,14,8};
  Orb(Context c){super(c);setContentDescription("Start voice command");setFocusable(true);setClickable(true);}
  @Override protected void onDraw(Canvas c){super.onDraw(c);float x=getWidth()/2f,y=getHeight()/2f,r=Math.min(x,y)*.74f;
   p.setStyle(Paint.Style.FILL);p.setShader(new RadialGradient(x,y,r*1.32f,new int[]{0xff1D817D,0xff123B48,0x00123B48},null,Shader.TileMode.CLAMP));c.drawCircle(x,y,r*1.32f,p);
   p.setShader(new LinearGradient(x-r,y-r,x+r,y+r,new int[]{0xff214C59,0xff132635,0xff0C1521},null,Shader.TileMode.CLAMP));c.drawCircle(x,y,r,p);p.setShader(null);
   p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(Math.max(1,r/70));p.setColor(0xff54F2D3);c.drawCircle(x,y,r,p);p.setColor(0x3354F2D3);c.drawCircle(x,y,r*1.13f,p);
   p.setStrokeWidth(Math.max(2,r/17));p.setStrokeCap(Paint.Cap.ROUND);float step=r*.112f;
   for(int i=0;i<wave.length;i++){p.setColor(i%3==0?0xffD0FFF4:0xff54F2D3);float h=wave[i]*r/78f;float pos=x+(i-(wave.length-1)/2f)*step;c.drawLine(pos,y-h/2,pos,y+h/2,p);}p.setStrokeCap(Paint.Cap.BUTT);p.setStyle(Paint.Style.FILL);
  }
 }
}