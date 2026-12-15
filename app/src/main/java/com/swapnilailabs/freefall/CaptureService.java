package com.swapnilailabs.freefall;
import android.app.*;
import android.content.*;
import android.content.pm.ServiceInfo;
import android.graphics.*;
import android.hardware.display.*;
import android.media.*;
import android.media.projection.*;
import android.os.*;
import android.util.DisplayMetrics;
import java.io.ByteArrayOutputStream;
public final class CaptureService extends Service {
 static volatile byte[] frame; static volatile String status="No capture"; static volatile boolean running;
 private MediaProjection projection; private VirtualDisplay display; private ImageReader reader; private HandlerThread worker; private Handler handler;
 private volatile boolean finished; private long captureAfter;
 @Override public IBinder onBind(Intent i){return null;}
 @Override public int onStartCommand(Intent i,int flags,int id){
 if(i==null||"stop".equals(i.getAction())){finish(false,"Capture cancelled");return START_NOT_STICKY;}
 if(running){return START_NOT_STICKY;}
 frame=null;status="Sharing screen. Switch to target app within 8 seconds.";running=true;finished=false;
 try{
 NotificationManager nm=getSystemService(NotificationManager.class);nm.createNotificationChannel(new NotificationChannel("capture","Screen capture",NotificationManager.IMPORTANCE_LOW));
 PendingIntent stop=PendingIntent.getService(this,1,new Intent(this,CaptureService.class).setAction("stop"),PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
 Notification n=new Notification.Builder(this,"capture").setSmallIcon(android.R.drawable.ic_menu_camera).setContentTitle("Freefall screen capture").setContentText("One frame after 8 seconds. Stop to discard.").setOngoing(true).addAction(new Notification.Action.Builder(null,"Stop / discard",stop).build()).build();
 if(Build.VERSION.SDK_INT>=29)startForeground(10,n,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);else startForeground(10,n);
 Intent data=Build.VERSION.SDK_INT>=33?i.getParcelableExtra("consent",Intent.class):i.getParcelableExtra("consent");
 if(data==null)throw new IllegalArgumentException();
 worker=new HandlerThread("capture");worker.start();handler=new Handler(worker.getLooper());
 projection=getSystemService(MediaProjectionManager.class).getMediaProjection(i.getIntExtra("result",0),data);
 projection.registerCallback(new MediaProjection.Callback(){@Override public void onStop(){finish(false,"Screen sharing ended");}},handler);
 DisplayMetrics dm=getResources().getDisplayMetrics();int w=dm.widthPixels,h=dm.heightPixels;
 if(Build.VERSION.SDK_INT>=30){android.graphics.Rect r=getSystemService(android.view.WindowManager.class).getMaximumWindowMetrics().getBounds();w=r.width();h=r.height();}
 double scale=Math.min(1.0,1280.0/Math.max(w,h));w=Math.max(1,(int)(w*scale));h=Math.max(1,(int)(h*scale));
 reader=ImageReader.newInstance(w,h,PixelFormat.RGBA_8888,2);
 captureAfter=SystemClock.elapsedRealtime()+8000;
 reader.setOnImageAvailableListener(r->{try(Image image=r.acquireLatestImage()){if(image==null||finished||SystemClock.elapsedRealtime()<captureAfter)return;Image.Plane p=image.getPlanes()[0];int width=image.getWidth(),height=image.getHeight();Bitmap padded=Bitmap.createBitmap(p.getRowStride()/p.getPixelStride(),height,Bitmap.Config.ARGB_8888);padded.copyPixelsFromBuffer(p.getBuffer());Bitmap cropped=Bitmap.createBitmap(padded,0,0,width,height);ByteArrayOutputStream out=new ByteArrayOutputStream();cropped.compress(Bitmap.CompressFormat.JPEG,85,out);if(cropped!=padded)cropped.recycle();padded.recycle();frame=out.toByteArray();finish(true,"Snapshot ready. Return to Freefall.");}catch(Exception e){finish(false,"Capture failed. Import a screenshot instead.");}},handler);
 display=projection.createVirtualDisplay("Freefall snapshot",w,h,dm.densityDpi,DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,reader.getSurface(),null,handler);
 handler.postDelayed(()->finish(false,"Capture timed out. Import a screenshot instead."),16000);
 }catch(Exception e){finish(false,"Screen capture unavailable. Import a screenshot instead.");}
 return START_NOT_STICKY;
 }
 private synchronized void finish(boolean keep,String message){if(finished)return;finished=true;if(!keep)frame=null;status=message;running=false;new Handler(Looper.getMainLooper()).post(()->{if(display!=null){display.release();display=null;}if(reader!=null){reader.close();reader=null;}if(projection!=null){projection.stop();projection=null;}if(worker!=null){worker.quitSafely();worker=null;}stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();});}
 @Override public void onDestroy(){finish(false,"Screen capture ended");super.onDestroy();}
}