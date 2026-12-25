import { Overview } from "./study-guide";
import { useState } from "react";
import { canvasKindLabel, canvasStatusLabel } from "../setup-data";
import { dateKey, dateTime, dayLabel, formatDate, fullDay, sessionTime, shiftDay,
  type Assignment, type Session, type Workspace } from "../planner";
import { AssignmentEditor, ScheduleEditor } from "./assignment";
import { Icon } from "./icons";
import { defaultInboxFilters, type InboxFilters } from "./workspace";

type Open = (id: string, session?: string) => void;
type AgendaProps = {
  sessions: Session[]; assignments: Assignment[]; zone: string; open: Open; toggle: (id: string) => void;
};

function Agenda({ sessions, assignments, zone, open, toggle, week = false, edit }: AgendaProps & { week?: boolean; edit?: (session: Session) => void }) {
  return <div className={week ? "group week-agenda" : "group"}>{sessions.map(session => {
    const item = assignments.find(value => value.id === session.assignmentId)!;
    return <div className="task-row" key={session.id}>
      <button className="check-control" aria-label={session.done ? `Reopen ${item.title}` : `Complete ${item.title}`} aria-pressed={session.done} onClick={() => toggle(session.id)}>
        <span className={session.done ? "task-check checked" : "task-check"}>{session.done && <Icon name="check" width={15} height={15} />}</span>
      </button>
      <button className="task-content" onClick={() => open(item.id, session.id)}>
        <span className="task-copy">
          {week && <span className="success-text small"><Icon name="check" width={14} /> {session.done ? "Complete" : "Scheduled"}{session.pinned && " · Pinned"}</span>}
          <span className="task-title">{item.title}</span><Overview item={item} />
          <span className="muted small">{sessionTime(session, zone)} · {item.course} · {session.minutes} min</span>
        </span>
        {!edit && <Icon name="chevron" className="muted" width={20} />}
      </button>
      {edit && <button className="week-edit-button" aria-label={`Edit time for ${item.title}`} onClick={() => edit(session)}><Icon name="clock" width={20} height={20} /></button>}
    </div>;
  })}</div>;
}

export function Today({ workspace, sessions, today, open, toggle, inbox, week, activity, focus }: {
  workspace: Workspace; sessions: Session[]; today: string; open: Open; toggle: AgendaProps["toggle"];
  inbox: () => void; week: () => void; activity: () => void; focus: (session: Session) => void;
}) {
  const { assignments, activeFocus, preferences: { zone } } = workspace;
  const tasks = sessions.filter(item => dateKey(item.start, zone) === today);
  const next = tasks.find(item => !item.done);
  const item = next && assignments.find(value => value.id === next.assignmentId);
  const total = tasks.reduce((sum, session) => sum + session.minutes, 0);
  const finished = tasks.filter(session => session.done).reduce((sum, session) => sum + session.minutes, 0);
  const upcoming = sessions.filter(session => !session.done && dateKey(session.start, zone) > today);
  return <div className="stack today-screen">
    <header>
      <div className="split">
        <div className="title-badge"><h1>Today</h1></div>
        <button className="round-button" aria-label="View activity and sync log" onClick={activity}><Icon name="history" /></button>
      </div>
      <p className="muted day-subtitle">{dayLabel(today, fullDay)}{total > 0 && ` · ${total} min planned`}</p>
    </header>
    <div className="today-grid"><div className="stack">
    {next && item ? <section>
      <div className="split"><h2 className="group-heading">Up next</h2><span className="small muted">{sessionTime(next, zone)}</span></div>
      <article className="group card-body compact-stack">
        <div><p className="small"><strong className="accent">{item.course}</strong>{item.due !== null && <span className="muted"> · Due {formatDate(item.due, zone, { weekday: "short", hour: "numeric", minute: "2-digit" })}</span>}</p>
          <h3>{item.title}</h3><Overview item={item} /></div>
        <div className="session-summary"><Icon name="chart" width={17} /> {next.minutes} min session · {sessions.filter(s => s.assignmentId === item.id && !s.done).reduce((sum, s) => sum + s.minutes, 0)} min total left</div>
        {activeFocus?.target.sessionId === next.id && <span className="badge focus-state"><Icon name="clock" width={16} />{activeFocus.runningSince === null ? "Focus paused" : "Focus active"}</span>}
        <div className="button-row">
          <button className="secondary-button" onClick={() => open(item.id, next.id)}>View details <Icon name="chevron" width={15} /></button>
          <button className="primary-button" onClick={() => focus(next)}><Icon name={activeFocus ? "clock" : "play"} />{activeFocus ? "Return to Focus" : `Start ${next.minutes}m Focus`}</button>
        </div>
      </article>
    </section> : <div className="group card-body compact-stack">
      <h3 className="accent"><Icon name={tasks.length ? "check" : "calendar"} /> {tasks.length ? "All sessions complete" : "No sessions today"}</h3>
      {!tasks.length && <p className="muted">Open an assignment in Inbox to schedule study time.</p>}
      <button className="primary-button" onClick={inbox}>Open Inbox</button>
    </div>}
    {tasks.length > 0 && <section className="group card-body compact-stack">
      <div className="split"><h2 className="group-heading">Today’s sessions</h2><button className="text-button" onClick={week}>View week <Icon name="chevron" width={16} /></button></div>
      <div className="compact-stack"><p className="small muted">{finished} of {total} planned minutes complete</p><progress max={total} value={finished} aria-label="Planned study time complete" /></div>
      <Agenda sessions={tasks} assignments={assignments} zone={zone} open={open} toggle={toggle} />
    </section>}
    </div>
    {upcoming.length > 0 && <section>
      <div className="split"><h2 className="group-heading">Upcoming sessions</h2><button className="text-button" onClick={week}>View week</button></div>
      <div className="group">{upcoming.map(value => {
        const assignment = assignments.find(entry => entry.id === value.assignmentId)!;
        return <button className="settings-row" key={value.id} onClick={() => open(assignment.id, value.id)}>
          <span><strong>{assignment.title}</strong><Overview item={assignment} /><small className="settings-detail muted">{formatDate(value.start, zone, dateTime)} · {assignment.course} · {value.minutes} min</small></span>
          <Icon name="chevron" width={16} />
        </button>;
      })}</div>
    </section>}
    </div>
  </div>;
}

export function Inbox({ workspace, today, open, save, filters, setFilters }: {
  workspace: Workspace; today: string; open: Open; save: (item: Assignment) => void;
  filters: InboxFilters; setFilters: (value: InboxFilters) => void;
}) {
  const { filter, query, course } = filters;
  const [adding, setAdding] = useState(false);
  const { assignments, sessions, preferences: { zone } } = workspace;
  const courses = [...new Set(assignments.map(item => item.course))].sort((a, b) => a.localeCompare(b));
  const cutoff = shiftDay(today, 3);
  const soon = (item: Assignment) => item.due !== null && dateKey(item.due, zone) < cutoff;
  const review = (item: Assignment) => !!item.canvas && !item.canvas.submitted && item.due === null;
  const active = assignments.filter(item => !item.done);
  const normalized = query.trim().toLocaleLowerCase();
  const visible = assignments.filter(item =>
    item.done === (filter === "Completed") && (!course || item.course === course) &&
    [item.title, item.course].some(value => value.toLocaleLowerCase().includes(normalized)) &&
    (filter !== "Due soon" || soon(item)) && (filter !== "Needs review" || review(item)))
    .sort((a, b) => (a.due ?? Infinity) - (b.due ?? Infinity) || a.title.localeCompare(b.title));
  const groups = [
    { name: "Needs review", items: visible.filter(item => !item.done && review(item)) },
    { name: "Due soon", items: visible.filter(item => !item.done && !review(item) && soon(item)) },
    { name: "Upcoming", items: visible.filter(item => !item.done && !review(item) && !soon(item)) },
    { name: "Completed", items: visible.filter(item => item.done) },
  ];
  function clear() { setFilters(defaultInboxFilters); }
  return <div className="stack inbox-screen">
    <header className="split"><div><h1>Inbox</h1><p className="page-subtitle">{active.length} active {active.length === 1 ? "item" : "items"} · {active.filter(review).length} needs review</p></div>
      <button className="primary-button" aria-label="Add assignment" onClick={() => setAdding(true)}><Icon name="plus" width={18} />Add assignment</button>
    </header>
    <div className="inbox-controls">
      <div className="search-field"><Icon name="search" width={20} height={20} />
        <input className="search-box" type="search" placeholder="Search assignments or courses" aria-label="Search assignments or courses" value={query} onChange={e => setFilters({ ...filters, query: e.target.value })} />
      </div>
      <div className="filter-selects">
        <div className="filter-chips" role="group" aria-label="Filter coursework">
          {["Active", "Due soon", "Needs review", "Completed"].map(value =>
            <button type="button" key={value} className={filter === value ? "filter-chip active" : "filter-chip"}
              aria-pressed={filter === value} onClick={() => setFilters({ ...filters, filter: value })}>
              {value === "Active" ? `All (${active.length})` : value}
            </button>)}
        </div>
        {courses.length > 1 && <select aria-label="Course filter" value={course} onChange={e => setFilters({ ...filters, course: e.target.value })}>
          <option value="">All courses</option>{courses.map(value => <option key={value}>{value}</option>)}
        </select>}
      </div>
    </div>
    {visible.length > 0 && <div className="inbox-grid">
      {[groups.slice(0, 2), groups.slice(2)].filter(column => column.some(group => group.items.length)).map((column, index) => <div className="stack" key={index}>
          {column.filter(group => group.items.length).map(group => <section key={group.name}>
            <div className="section-heading"><h2 className="group-heading">{group.name}</h2>{group.name === "Needs review" && <span className="badge warning-badge"><Icon name="alert" width={14} />{group.items.length} to review</span>}</div>
            <div className="group">
            {group.items.map(item => {
              const scheduled = sessions.filter(value => value.assignmentId === item.id);
              const shortage = !item.done && item.estimate ? Math.max(0, item.estimate - scheduled.reduce((sum, value) => sum + value.minutes, 0)) : 0;
              return <button className="settings-row coursework-row" key={item.id} onClick={() => open(item.id)}>
                <span><small className={review(item) && !item.done ? "settings-detail warning" : shortage ? "settings-detail accent" : scheduled.length ? "settings-detail success-text" : "settings-detail muted"}>
                  {item.course}{review(item) && !item.done ? " · Check due date" : shortage ? ` · ${shortage}m unscheduled` : scheduled.length ? " · Scheduled" : item.due === null ? " · Undated" : ""}</small>
                  <strong>{item.title}</strong><Overview item={item} />
                  <small className="settings-detail muted">{item.due !== null ? `${!item.done && item.due < Date.now() ? "Overdue" : "Due"} ${formatDate(item.due, zone, dateTime)}` : "No due date"}
                    {item.steps.length > 0 && ` · ${item.steps.length} ${item.steps.length === 1 ? "step" : "steps"}`}
                    {item.estimate && ` · ${item.estimate} min`}{item.canvas && ` · ${canvasKindLabel(item.canvas.kind)} · Canvas: ${canvasStatusLabel(item.canvas.submissionStatus, item.canvas.submitted)}`}
                  </small>
                </span><Icon name="chevron" className="muted" width={16} />
              </button>;
            })}
            </div></section>)}
      </div>)}
    </div>}
    {!visible.length && <div className="group card-body compact-stack">
      <strong>{!assignments.length && filter === "Active" && !normalized ? "No assignments yet" : "No matching assignments"}</strong>
      {!assignments.length && filter === "Active" && !normalized
        ? <p className="muted">Add an assignment to get started.</p>
        : <><p className="muted">Try a different search or filter.</p><button className="secondary-button" onClick={clear}>Clear filters</button></>}
    </div>}
    {adding && <AssignmentEditor zone={zone} close={() => setAdding(false)} save={item => { save(item); clear(); setAdding(false); }} />}
  </div>;
}

export function Week({ day, selectDay, singleDay, today, sessions, assignments, zone, open, toggle, workspace, saveSession, removeSession }: AgendaProps & {
  day: string; selectDay: (day: string, singleDay: boolean) => void; singleDay: boolean; today: string;
  workspace: Workspace; saveSession: (session: Session) => void; removeSession: (id: string) => void;
}) {
  const [editing, setEditing] = useState<Session | null>(null);
  const [showAllUnscheduled, setShowAllUnscheduled] = useState(false);
  const editingAssignment = editing && assignments.find(item => item.id === editing.assignmentId);
  const monday = shiftDay(day, -((new Date(day).getUTCDay() + 6) % 7));
  const days = Array.from({ length: 7 }, (_, index) => shiftDay(monday, index));
  const last = days[6];
  const tasks = sessions.filter(session => {
    const date = dateKey(session.start, zone);
    return date >= monday && date <= last;
  });
  const unscheduled = assignments.flatMap(item => {
    const deadline = item.due !== null ? dateKey(item.due, zone) : null;
    const scheduled = sessions.filter(session => session.assignmentId === item.id);
    const shortage = item.estimate === null ? 0 : Math.max(0, item.estimate - scheduled.reduce((sum, session) => sum + session.minutes, 0));
    if (item.done || (scheduled.length > 0 && !shortage)) return [];
    if (deadline && (deadline < monday || deadline > last) && !tasks.some(session => session.assignmentId === item.id)) return [];
    return [{ item, shortage }];
  });
  const unscheduledLimit = 8;
  const visibleUnscheduled = showAllUnscheduled ? unscheduled : unscheduled.slice(0, unscheduledLimit);
  const short = { month: "short", day: "numeric" } as const;
  function move(target: string) {
    if (target < monday || target > last) setShowAllUnscheduled(false);
    selectDay(target, false);
  }
  const minutes = tasks.reduce((sum, task) => sum + task.minutes, 0);
  return <div className="stack week-screen">
    <header className="week-header">
      <div className="split week-controls">
        <div><h1>Week</h1><p className="page-subtitle">{dayLabel(monday, short)} – {dayLabel(last, short)} · {minutes} min study planned</p></div>
        <div className="button-row">
          <button className="secondary-button" onClick={() => move(today)}>Today</button>
          <button className="round-button back-button" aria-label="Previous week" onClick={() => move(shiftDay(day, -7))}><Icon name="chevron" width={18} /></button>
          <button className="round-button" aria-label="Next week" onClick={() => move(shiftDay(day, 7))}><Icon name="chevron" width={18} /></button>
        </div>
      </div>
      <div className="week-strip" aria-label="Week days">
        {days.map(date => <button key={date} className={date === day ? "day active" : "day"} aria-pressed={date === day} aria-label={dayLabel(date, fullDay)}
          onClick={() => selectDay(date, true)}>
          <span>{dayLabel(date, { weekday: "short" })}</span><strong>{Number(date.slice(-2))}</strong>
        </button>)}
      </div>
    </header>
    <div className={unscheduled.length ? "week-grid" : "week-grid no-unscheduled"}>
      <section className="week-todos">
        <div className="split section-heading">
          {singleDay ? <button className="secondary-button" onClick={() => move(day)}>Show all week</button> : <h2 className="group-heading">All week to-dos ({tasks.length})</h2>}
          <span className="muted small">{minutes} min study</span>
        </div>
        {!tasks.length && !singleDay && <p className="empty group">Nothing scheduled this week</p>}
        <div className={singleDay ? "week-days single-day" : "week-days"}>
          {(singleDay ? [day] : days).map(date => {
            const entries = tasks.filter(task => dateKey(task.start, zone) === date);
            if (!entries.length && !singleDay) return null;
            return <section key={date} className="compact-stack"><div className="split day-heading"><strong>{dayLabel(date, fullDay)}{date === today && " · Today"}</strong>
              <span className="muted small">{entries.reduce((sum, entry) => sum + entry.minutes, 0)} min</span></div>
              {entries.length ? <Agenda week edit={setEditing} sessions={entries} assignments={assignments} zone={zone} open={open} toggle={toggle} /> : <p className="muted group empty">Nothing scheduled this day.</p>}
            </section>;
          })}
        </div>
      </section>
      {unscheduled.length > 0 && <aside className="week-unscheduled">
        <div className="split section-heading"><h2 className="group-heading warning">Unscheduled to-dos</h2><span className="muted small">{unscheduled.length} {unscheduled.length === 1 ? "item" : "items"}</span></div>
        <div className="group">
          {visibleUnscheduled.map(({ item, shortage }) => <div className="settings-row coursework-row" key={item.id}>
            <div><small className={shortage ? "settings-detail warning" : "settings-detail muted"}>{shortage > 0 && `${shortage} min short · `}{item.due !== null ? `Due ${formatDate(item.due, zone, dateTime)}` : "Undated"}</small><strong>{item.title}</strong><Overview item={item} /><small className="settings-detail muted">{item.course}</small></div>
            <button className="secondary-button" aria-label={`Plan ${item.title}`} onClick={() => open(item.id)}>Plan</button>
          </div>)}
          {unscheduled.length > unscheduledLimit && <div className="settings-row unscheduled-toggle">
            <button type="button" className="text-button" aria-expanded={showAllUnscheduled} onClick={() => setShowAllUnscheduled(value => !value)}>
              {showAllUnscheduled ? "Show less" : `Show more (${unscheduled.length - unscheduledLimit})`}
            </button>
          </div>}
        </div>
      </aside>}
    </div>
    {editing && editingAssignment && <ScheduleEditor original={editing} workspace={workspace} assignment={editingAssignment}
      close={() => setEditing(null)} save={value => { saveSession(value); setEditing(null); }} remove={id => { removeSession(id); setEditing(null); }} />}
  </div>;
}
