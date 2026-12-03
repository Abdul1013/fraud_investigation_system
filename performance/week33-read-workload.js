/*
 * FILE: performance/week33-read-workload.js
 * PURPOSE: Run the same authorized evidence workload before and after optimization.
 * OWNER: Knowledge & Evidence / Platform
 * SINCE: week-33
 * RELATED: PerformanceHarnessTest
 * NOTES: Credentials arrive only through the process environment; no header/body secrets enter the summary.
 */
import http from 'k6/http';
import {check} from 'k6';
import {Trend,Rate,Counter} from 'k6/metrics';
const latency=new Trend('evidence_latency',true);
const failures=new Rate('evidence_failures');
const requests=new Counter('evidence_requests');
export const options={vus:2,duration:'20s',summaryTrendStats:['avg','med','p(95)','p(99)','min','max'],
  systemTags:['status','method','name','error_code'],thresholds:{evidence_failures:['rate==0'],checks:['rate==1']}};
export function setup(){
  const response=http.get(__ENV.PERF_URL+'/v1/security/csrf',{headers:{Authorization:__ENV.PERF_AUTHORIZATION},tags:{name:'csrf-bootstrap'}});
  if(response.status!==200)throw new Error('Authenticated CSRF bootstrap rejected');
  return {header:response.json('headerName'),token:response.json('token'),cookie:'JSESSIONID='+response.cookies.JSESSIONID[0].value};
}
export default function(data){
  const headers={Authorization:__ENV.PERF_AUTHORIZATION,'Content-Type':'application/json',Cookie:data.cookie};headers[data.header]=data.token;
  const response=http.post(__ENV.PERF_URL+'/v1/cases/perf-case/evidence',JSON.stringify({query:'What transaction receipt evidence is required for human review?',corpusVersion:1,strategy:'VECTOR',limit:5}),{headers,tags:{name:'case-evidence'}});
  let valid=false;
  if(response.status===200){const body=response.json();valid=body.passages.length===1&&body.passages[0].citation.sourceId==='performance-policy'&&body.passages[0].citation.sourceVersion===1&&body.passages[0].text===__ENV.PERF_EXPECTED_EVIDENCE;}
  latency.add(response.timings.duration);failures.add(!valid);requests.add(1);
  check(response,{'authorized evidence and exact source version':()=>valid});
}
export function handleSummary(data){return {[__ENV.PERF_SUMMARY_PATH]:JSON.stringify(data,null,2)};}
