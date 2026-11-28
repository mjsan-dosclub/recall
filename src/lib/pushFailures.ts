// Only finite, known codes may enter operational logs. Never include provider
// bodies/messages, endpoints, keys, account IDs or notification content.
export const pushReasons=new Set(['BadAuthorizationHeader','BadJwtToken','BadVapidPublicKey','BadWebPushRequest','BadWebPushToken','BadPath','DeviceTokenNotForTopic','ExpiredToken','Forbidden','IdleTimeout','InternalServerError','MethodNotAllowed','PayloadTooLarge','ServiceUnavailable','Shutdown','TooManyRequests','Unregistered']);
const networkCodes=new Set(['CERT_HAS_EXPIRED','DEPTH_ZERO_SELF_SIGNED_CERT','ECONNREFUSED','ECONNRESET','ENOTFOUND','ETIMEDOUT','UND_ERR_CONNECT_TIMEOUT','UND_ERR_SOCKET']);
export function pushFailureCode(value:unknown){
 const error=value as {statusCode?:number;reason?:string;name?:string;cause?:{code?:string}}|null;
 if(error?.statusCode&&Number.isInteger(error.statusCode)&&error.statusCode>=400&&error.statusCode<=599)return `http_${error.statusCode}${error.reason&&pushReasons.has(error.reason)?`_${error.reason}`:''}`;
 if(error?.name==='TimeoutError')return 'request_timeout';
 if(error?.name==='AbortError')return 'request_aborted';
 if(error?.cause?.code&&networkCodes.has(error.cause.code))return `network_${error.cause.code}`;
 if(error?.name==='TypeError')return 'network_or_subscription_error';
 return 'push_error';
}
export function countFailure(counts:Record<string,number>,value:unknown){const code=pushFailureCode(value);counts[code]=(counts[code]||0)+1}
