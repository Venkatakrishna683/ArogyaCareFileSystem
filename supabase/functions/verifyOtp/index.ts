// ... Top same - OTP check varaku same ...

    const email = p10 + "@arogya.demo";
    try {
      // FIX - Mark - Try Lopala - Fail Ayithe Rollback Avthundi!
      const markRes = await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json", Prefer: "resolution=ignore-duplicates,return=representation" }, body: JSON.stringify({ phone: p10, otp: otp, used_at: new Date().toISOString() }) });
      const markRows = await markRes.json();
      if (markRes.status === 409 || (Array.isArray(markRows) && markRows.length === 0)) return new Response(JSON.stringify({ success: false, error: "OTP_ALREADY_USED" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      if (!markRes.ok) throw new Error("OTP_STORE_FAILED");
      const newPass = crypto.randomUUID() + "Aa1!";
      let userId = "";
      const createRes = await fetch(baseUrl + "/auth/v1/admin/users", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: newPass, email_confirm: true, phone: "+91" + p10, phone_confirm: true, user_metadata: { phone: p10 } }) });
      if (createRes.ok) {
        const created = await createRes.json();
        userId = created.id || created.user?.id || "";
      } else {
        let found: any = null;
        for (let page = 1; page <= 10 && !found; page++) {
          const listRes = await fetch(baseUrl + "/auth/v1/admin/users?page=" + page + "&per_page=100", { headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
          if (!listRes.ok) break;
          const listData = await listRes.json();
          const users = listData?.users || [];
          found = users.find((u: any) => u.email === email);
          if (users.length < 100) break;
        }
        userId = found?.id || "";
        if (userId) {
          const updRes = await fetch(baseUrl + "/auth/v1/admin/users/" + userId, { method: "PUT", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ password: newPass, phone: "+91" + p10, phone_confirm: true, user_metadata: { phone: p10 } }) });
          if (!updRes.ok) throw new Error("PASSWORD_ROTATION_FAILED");
        }
      }
      if (!userId) throw new Error("USER_NOT_FOUND");
      const loginRes = await fetch(baseUrl + "/auth/v1/token?grant_type=password", { method: "POST", headers: { apikey: anonKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: newPass }) });
      if (!loginRes.ok) throw new Error("LOGIN_FAILED");
      const session = await loginRes.json();
      return new Response(JSON.stringify({ success: true, access_token: session.access_token, refresh_token: session.refresh_token }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    } catch (e) {
      const delRes = await fetch(baseUrl + "/rest/v1/demo_otp_used?phone=eq." + p10 + "&otp=eq." + otp, { method: "DELETE", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
      if (!delRes.ok) {
        const delRetry = await fetch(baseUrl + "/rest/v1/demo_otp_used?phone=eq." + p10 + "&otp=eq." + otp, { method: "DELETE", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
        if (!delRetry.ok) return new Response(JSON.stringify({ success: false, error: "OTP_ROLLBACK_FAILED" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      return new Response(JSON.stringify({ success: false, error: "LOGIN_FAILED", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }