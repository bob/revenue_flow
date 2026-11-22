import Link from "next/link";
import { connection } from "next/server";
import { dashboardContext } from "@/lib/dashboard";

export default async function CustomersPage() {
  await connection();
  const context = await dashboardContext();
  if (context.state === "error") return <p role="alert">Could not load the workspace.</p>;
  if (context.state === "forbidden") return <p>Access to the Stripe workspace is required.</p>;
  const { data: customers, error: customersError } = await context.db
    .from("customers")
    .select("id, name, email")
    .eq("workspace_id", context.workspaceId)
    .order("name");

  if (customersError) {
    return <p role="alert">Could not load customers. Please try again.</p>;
  }

  return (
    <section>
      <h1 className="text-2xl font-semibold">Customers</h1>
      <p className="mt-2 text-slate-600">Customer history for the Stripe sandbox.</p>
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
