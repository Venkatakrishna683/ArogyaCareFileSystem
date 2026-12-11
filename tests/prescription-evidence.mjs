const messages = new Set([
  'Invalid or unsupported prescription image', 'Corrupted or truncated prescription image',
  'Missing or oversized prescription image', 'Prescription image exceeds 5 MiB',
  'Upload a valid image before confirming', 'Draft already has an uploaded image',
  'Idempotency key conflict', 'Review the current draft version before confirming',
  'Open draft not found', 'Draft not found', 'Image upload failed',
  'Image retrieval failed', 'Unexpected prescription service error',
]);
const codes = new Set(['invalid_credentials', 'email_not_confirmed', 'PT404', 'PT409']);

export function evidenceError(payload) {
  if (messages.has(payload?.error)) return payload.error;
  const code = payload?.error_code ?? payload?.code;
  return codes.has(code) ? code : '';
}

export function evidenceRoute(path) {
  const route = path.split('?')[0];
  if (/^\/storage\/v1\/object\/(?:authenticated|public)\//.test(route)) {
    return route.split('/').slice(0, 5).join('/') + '/{bucket}/{object}';
  }
  if (route.startsWith('/storage/v1/object/')) return '/storage/v1/object/{bucket}/{object}';
  if (/^\/functions\/v1\/v1\/patients\/[^/]+\/drafts$/.test(route)) {
    return '/functions/v1/v1/patients/{id}/drafts';
  }
  const draft = /^\/functions\/v1\/v1\/drafts\/[^/]+(\/(?:review|confirm|image))?$/.exec(route);
  if (draft) return '/functions/v1/v1/drafts/{id}' + (draft[1] ?? '');
  if (/^\/auth\/v1\/(?:signup|token|logout)$/.test(route) ||
      /^\/rest\/v1\/(?:prescriptions|prescription_medicines|rpc\/prescription_write_v3)$/.test(route)) return route;
  return '{route omitted}';
}
