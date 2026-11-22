import Link from "next/link";
import { connection } from "next/server";
import { createClient } from "@/lib/supabase/server";

export default async function CustomersPage() {
  await connection();
  const supabase = await createClient();
  const { data: auth, error: authError } = await supabase.auth.getUser();

  if (authError || !auth.user) {
    return (
      <section>
        <h1 className="text-2xl font-semibold">Customers</h1>
        <p className="mt-2">No active session. <Link className="text-blue-700 underline" href="/demo-sign-in">Sign in locally</Link>.</p>
      </section>
    );
  }

  const { data: membership, error: membershipError } = await supabase
    .from("workspace_members")
    .select("workspace_id")
    .eq("user_id", auth.user.id)
    .order("created_at")
    .limit(1)
    .maybeSingle();

  if (membershipError) {
    return <p role="alert">Could not load the workspace. Please try again.</p>;
  }
  if (!membership) {
    return <p>No workspace yet. Complete the local SQL setup in section 4.3.</p>;
  }

  const { data: customers, error: customersError } = await supabase
    .from("customers")
    .select("id, name, email")
    .eq("workspace_id", membership.workspace_id)
    .order("name");

  if (customersError) {
    return <p role="alert">Could not load customers. Please try again.</p>;
  }

  return (
    <section>
      <h1 className="text-2xl font-semibold">Customers</h1>
      <p className="mt-2 text-slate-600">Fictional customers in your demo workspace.</p>
      {customers.length === 0 ? (
        <p className="mt-4">No customers in this workspace yet.</p>
      ) : (
        <ul className="mt-4 space-y-3">
          {customers.map((customer) => (
            <li key={customer.id} className="rounded border border-slate-200 bg-white p-4">
              <Link className="font-semibold text-blue-700 underline" href={`/customers/${customer.id}`}>{customer.name}</Link>
              {customer.email && <p className="text-slate-600">{customer.email}</p>}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
