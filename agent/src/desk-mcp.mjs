import {instructions,validateArguments,toolFailure} from "./desk-guidance.mjs";
import {ExecutionContext,ToolRegistry} from "./tool-registry/index.mjs";
// Local stdio MCP transport. The process never receives the application's owner token.
import { readFile } from "node:fs/promises";
import { createInterface } from "node:readline";
import { deskClient } from "./desk-tools.mjs";
import { appDeskClient } from "./desk-app.mjs";
const grant = process.argv[2] ? JSON.parse(await readFile(process.argv[2], "utf8")) :
  {url:process.env.COURSIVE_DESK_URL, key:process.env.COURSIVE_DESK_KEY};
const client = grant.key ? deskClient(grant.url, grant.key) : appDeskClient();
const registry = new ToolRegistry(new ExecutionContext(grant.key?"scoped":"app",{identity:"stdio",receiptScope:"session"}),[],client);
const running = new Map();
const send = response => process.stdout.write(JSON.stringify({jsonrpc:"2.0",...response})+"\n");
const versions = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"];
async function dispatch(req){
 if(req.jsonrpc!=="2.0" || typeof req.method!=="string")return;
 if(req.method==="notifications/cancelled"){running.get(req.params?.requestId)?.abort();return;}
 if(req.id==null)return;
 const reply = result=>send({id:req.id,result});
 switch(req.method){
 case "initialize":return reply({protocolVersion:versions.includes(req.params?.protocolVersion)?req.params.protocolVersion:versions[0],capabilities:{tools:{}},instructions:instructions(!!grant.key),serverInfo:{name:"coursive",version:"2.0"}});
 case "ping":return reply({});
 case "tools/list":return reply({tools:registry.list()});
 case "tools/call":{
  const ac=new AbortController();running.set(req.id,ac);
  try{
   validateArguments(registry.require(req.params?.name).tool.inputSchema,req.params?.arguments??{});
   return reply({content:await registry.execute(req.params?.name,req.params?.arguments??{},ac.signal)});}
  catch(e){return reply({isError:true,structuredContent:toolFailure(e,client.foreground?.()),content:[{type:"text",text:e.message}]});}
  finally{running.delete(req.id);}
 }
 default:return send({id:req.id,error:{code:-32601,message:"Method not found"}});
 }
}
const input=createInterface({input:process.stdin,crlfDelay:Infinity});
input.on("line",line=>{
 if(line.length>1024*1024)return send({id:null,error:{code:-32600,message:"Request too large"}});
 try{void dispatch(JSON.parse(line)).catch(()=>send({id:null,error:{code:-32603,message:"Request failed"}}));}
 catch{send({id:null,error:{code:-32700,message:"Invalid JSON"}});}
});
input.on("close",()=>{for(const c of running.values())c.abort();});
