import { useState } from 'react'

const roleLabels = { administrator: 'Administrator', supervisor: 'Data Analyst', staff: 'Farm Staff' }

function EmployeeRow({ employee, onSave, saving }) {
  const [draft, setDraft] = useState({
    is_active: employee.is_active,
  })
  return <tr>
    <td>{employee.display_name}</td><td>{employee.email}</td>
    <td>{roleLabels[employee.role] || employee.role}</td>
    <td><input aria-label={`Active status for ${employee.email}`} type="checkbox" checked={draft.is_active} onChange={event => setDraft({ ...draft, is_active: event.target.checked })} /></td>
    <td>{employee.role === 'staff' && employee.is_active
      ? <span className={`status ${employee.is_on_duty ? '' : 'gold'}`}>{employee.is_on_duty ? 'On duty' : 'Off duty · Sign in to activate'}</span>
      : <span className="muted">—</span>}</td>
    <td><button className="primary" type="button" disabled={saving} onClick={() => onSave({ ...employee, is_active: draft.is_active })}>{saving ? 'Saving…' : 'Save'}</button></td>
  </tr>
}

export default function EmployeeManager({ employees = [], onSave, saving }) {
  const [showAdd, setShowAdd] = useState(false)
  const [draft, setDraft] = useState({ email: '', display_name: '', role: 'staff' })
  const submit = async event => {
    event.preventDefault()
    const saved = await onSave({ ...draft, is_active: true, is_on_duty: false })
    if (saved) {
      setDraft({ email: '', display_name: '', role: 'staff' })
      setShowAdd(false)
    }
  }
  return <article className="card employee-panel">
    <div className="card-head"><strong>Employee access</strong><button className="primary" type="button" onClick={() => setShowAdd(value => !value)}>{showAdd ? 'Cancel' : '＋ Add employee access'}</button></div>
    <p>Add a name and work email here. New staff receive an invitation to set a password; an existing login can be assigned directly.</p>
    {showAdd && <form className="employee-add-form" onSubmit={submit}>
      <label>Work email<input type="email" required value={draft.email} onChange={event => setDraft({ ...draft, email: event.target.value })} /></label>
      <label>Display name<input required value={draft.display_name} onChange={event => setDraft({ ...draft, display_name: event.target.value })} /></label>
      <button className="primary" disabled={saving}>{saving ? 'Creating account…' : 'Create staff account'}</button>
    </form>}
    <div className="table-wrap"><table><thead><tr><th>Name</th><th>Work email</th><th>Role</th><th>Active</th><th>Availability</th><th>Action</th></tr></thead><tbody>
      {employees.map(employee => <EmployeeRow key={employee.id} employee={employee} onSave={onSave} saving={saving} />)}
      {!employees.length && <tr><td colSpan="6">No employee profiles are set up yet.</td></tr>}
    </tbody></table></div>
  </article>
}
