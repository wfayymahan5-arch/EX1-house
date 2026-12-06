import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.119.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const reply=(status:number,data:Record<string,unknown>)=>new Response(JSON.stringify(data),{status,headers:{...cors,"Content-Type":"application/json"}});
const sendPush = async (baseUrl:string,serviceKey:string,userId:string,title:string,message:string,notificationId:string) => {
 try {
  const response=await fetch(`${baseUrl}/functions/v1/send-fcm-notification`,{
   method:"POST",
   headers:{Authorization:`Bearer ${serviceKey}`,apikey:serviceKey,"Content-Type":"application/json"},
   body:JSON.stringify({user_id:userId,title,body:message,notification_id:notificationId})
  });
  const result=await response.json().catch(()=>({}));
  return {configured:result.configured!==false && response.status!==503,sent:Number(result.sent??0),failed:Number(result.failed??0)};
 } catch(error) {
  console.error("FCM push invocation failed:",error instanceof Error?error.message:"unknown");
  return {configured:true,sent:0,failed:1};
 }
};

Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply(405,{error:"روش درخواست مجاز نیست."});
 const url=Deno.env.get("SUPABASE_URL")??"",anon=Deno.env.get("SUPABASE_ANON_KEY")??"",service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")??"",token=(req.headers.get("Authorization")??"").replace(/^Bearer\s+/i,"");
 if(!url||!anon||!service||!token)return reply(401,{error:"نشست ورود معتبر نیست."});
 const caller=createClient(url,anon,{global:{headers:{Authorization:`Bearer ${token}`}},auth:{persistSession:false,autoRefreshToken:false}});
 const {data:auth,error:authErr}=await caller.auth.getUser(token);if(authErr||!auth.user)return reply(401,{error:"ورود معتبر نیست."});
 const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:owner,error:ownerErr}=await admin.rpc("is_system_owner",{p_user_id:auth.user.id});if(ownerErr||owner!==true)return reply(403,{error:"فقط مالک اصلی می‌تواند اعلان مستقیم ارسال کند."});
 let body:{user_id?:string;title?:string;body?:string};try{body=await req.json();}catch{return reply(400,{error:"درخواست معتبر نیست."});}
 const userId=String(body.user_id??""),title=String(body.title??"").trim(),message=String(body.body??"").trim();
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(userId)||!title||title.length>100||!message||message.length>1000)return reply(400,{error:"کاربر، عنوان یا متن اعلان معتبر نیست."});
 const {data:profile,error:profileErr}=await admin.from("profiles").select("id").eq("id",userId).maybeSingle();
 if(profileErr||!profile)return reply(404,{error:"کاربر انتخاب‌شده پیدا نشد."});
 const {data:notice,error:insertErr}=await admin.from("user_notifications").insert({user_id:userId,notification_type:"admin_message",title,body:message}).select("id,created_at").single();
 if(insertErr){console.error("Admin notification insert:",insertErr);return reply(500,{error:"ثبت اعلان در حساب کاربر انجام نشد."});}
 const push=await sendPush(url,service,userId,title,message,notice.id);\n return reply(200,{success:true,notification_id:notice.id,created_at:notice.created_at,push_sent:push.sent>0,push});
});