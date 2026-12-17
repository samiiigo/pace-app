"use client";

import { useEffect, useState } from "react";
import { Icon, type IconName } from "./components/icons";

type Tab = "Today" | "Inbox" | "Week" | "Settings";
type Task = { id: number; title: string; course: string; assignment: string; duration: number; time: string; due: string; color: string; icon: IconName; steps: string[] };
const tasks: Task[] = [
 { id: 1, title: "Implement the starter code", course: "CS 3398", assignment: "Software Engineering · Lab 4", duration: 50, time: "9:00 AM", due: "Tomorrow, 11:59 PM", color: "blue", icon: "code", steps: ["Read the assignment and starter code", "Implement the required changes", "Run tests and verify output"] },
 { id: 2, title: "Review practice problems", course: "MATH 3376", assignment: "Applied Linear Algebra · Review", duration: 45, time: "11:30 AM", due: "Friday, 5:00 PM", color: "purple", icon: "chart", steps: ["Review lecture notes", "Solve the practice problems", "Check solutions"] },
 { id: 3, title: "Outline discussion response", course: "ENGL 2310", assignment: "Literature · Discussion 6", duration: 30, time: "2:00 PM", due: "Friday, 11:59 PM", color: "orange", icon: "book", steps: ["Read the assigned excerpt", "Outline the response", "Write and review the draft"] },
];
const tabs: {name: Tab; icon: IconName}[] = [{name:"Today",icon:"today"},{name:"Inbox",icon:"inbox"},{name:"Week",icon:"calendar"},{name:"Settings",icon:"settings"}];
const days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

export default function Pace() {
 const [tab,setTab] = useState<Tab>("Today");
 const [done,setDone] = useState<number[]>([]);
 const [selected,setSelected] = useState<Task|null>(null);
 const [focus,setFocus] = useState<Task|null>(null);
 const [running,setRunning] = useState(false);
 const [elapsed,setElapsed] = useState(0);
 const [theme,setTheme] = useState("system");
 const [filter,setFilter] = useState("All");
 const [day,setDay] = useState(2);
 const remaining = tasks.filter(t=>!done.includes(t.id));
 const next = remaining[0];
 const completedMinutes = tasks.filter(t=>done.includes(t.id)).reduce((n,t)=>n+t.duration,0);
 const total = tasks.reduce((n,t)=>n+t.duration,0);
 useEffect(()=>{document.documentElement.dataset.theme=theme;},[theme]);
 useEffect(()=>{if(!running)return;const interval=setInterval(()=>setElapsed(n=>n+1),1000);return()=>clearInterval(interval);},[running]);
 useEffect(()=>{const onKey=(event:KeyboardEvent)=>{if(event.key==="Escape")setSelected(null);};window.addEventListener("keydown",onKey);return()=>window.removeEventListener("keydown",onKey);},[]);
 function start(task:Task){if(!focus || focus.id!==task.id){setElapsed(0);setFocus(task);}setSelected(null);setRunning(true);}
 function toggle(id:number){setDone(d=>d.includes(id)?d.filter(x=>x!==id):[...d,id]);}
 function navigate(name:Tab){setTab(name);setSelected(null);if(name==="Today")setDay(2);}
 const time = [Math.floor(elapsed/3600),Math.floor(elapsed/60)%60,elapsed%60].map(n=>String(n).padStart(2,"0")).join(":");
 const agenda = (items:Task[]) => <div className="group">{items.map(task=><div className="task-row" key={task.id}>
   <button className={`task-check ${done.includes(task.id)?"checked":""}`} aria-label={done.includes(task.id)?`Reopen ${task.title}`:`Complete ${task.title}`} onClick={()=>toggle(task.id)}>{done.includes(task.id)&&<Icon name="check" width={15} height={15}/>}</button>
   <button className="task-content" onClick={()=>setSelected(task)}><span className={`course-icon ${task.color}`}><Icon name={task.icon}/></span><span className="task-copy"><span className="task-title">{task.title}</span><span className="muted task-meta">{task.course} · {task.duration} min</span></span><span className="task-time">{task.time}</span><Icon name="chevron" className="muted" width={16}/></button>
 </div>)}{!items.length&&<div className="empty">Nothing scheduled here.</div>}</div>;
 return <div className="app-shell">
  <aside className="sidebar"><div className="brand"><span className="brand-mark"><Icon name="today" width={25} height={25}/></span>Pace</div><nav aria-label="Main navigation">{tabs.map(item=><button key={item.name} onClick={()=>navigate(item.name)} aria-current={tab===item.name?"page":undefined} className={tab===item.name?"nav-item active":"nav-item"}><Icon name={item.icon}/>{item.name}{item.name==="Inbox"&&<span className="nav-count">{remaining.length}</span>}</button>)}</nav><div className="sidebar-bottom"><span className="profile">S</span><div><strong>Student workspace</strong><span className="muted">Preview mode</span></div></div></aside>
  <main className="workspace">
    <header className="page-header"><div><div className="eyebrow">{tab==="Today"?"Wednesday, December 16":"Pace"}</div><h1>{tab}</h1></div><button className="round-button" aria-label="Settings" onClick={()=>navigate("Settings")}><Icon name="settings"/></button></header>
    {tab==="Today"&&<><div className="week-strip" aria-label="Preview week">{days.map((d,i)=><button key={d} className={i===day?"day active":"day"} aria-pressed={i===day} onClick={()=>{setDay(i);if(i!==2)setTab("Week")}}><span>{d}</span><strong>{14+i}</strong><i className={i===2?"day-dot":"day-dot blank"}/></button>)}</div>
    <div className="dashboard-grid"><div className="main-column"><section><h2>Up next</h2>{next?<article className="next-card"><div className="next-meta"><span className={`course-icon ${next.color}`}><Icon name={next.icon}/></span><div><strong>{next.course}</strong><div className="muted">{next.assignment.split(" · ")[1]}</div></div><span className="duration"><Icon name="clock" width={16}/>{next.duration} min</span></div><h3>{next.title}</h3><p className="muted">{next.assignment}</p><div className="due"><Icon name="calendar" width={17}/> Due {next.due}</div><div className="next-actions"><button className="primary-button" onClick={()=>start(next)}><Icon name="play"/> Start focus</button><button className="secondary-button" onClick={()=>setSelected(next)}>View assignment <Icon name="chevron" width={16}/></button></div></article>:<div className="group empty"><Icon name="check"/> All sessions complete. Nice work!</div>}</section>
    <section><div className="section-heading"><h2>Today's sessions</h2><button className="text-button" onClick={()=>navigate("Week")}>View week <Icon name="chevron" width={16}/></button></div>{agenda(tasks)}</section></div>
    <aside className="right-column"><section><h2>Daily progress</h2><div className="group progress-card"><div className="progress-top"><div><div className="progress-value">{completedMinutes}<span> / {total} min</span></div><p className="muted">Planned study time completed</p></div><div className="ring" style={{"--progress":`${completedMinutes/total*100}%`} as React.CSSProperties}><span>{Math.round(completedMinutes/total*100)}%</span></div></div><div className="progress-track"><div style={{width:`${completedMinutes/total*100}%`}}/></div><div className="progress-footer"><span>{done.length} of {tasks.length} sessions</span><span>{total-completedMinutes} min left</span></div></div></section>
    <section><h2>Plan status</h2><div className="group status-card"><div className="status-row"><span className="status-icon green"><Icon name="check"/></span><div><strong>No scheduling conflicts</strong><p className="muted">In this sample plan</p></div></div><div className="status-row"><span className="status-icon blue"><Icon name="refresh"/></span><div><strong>Canvas not connected</strong><p className="muted">Showing sample assignments</p></div></div></div></section></aside></div></>}
    {tab==="Inbox"&&<section><div className="filters" aria-label="Assignment filters">{["All","Incomplete","Completed"].map(f=><button key={f} onClick={()=>setFilter(f)} aria-pressed={filter===f} className={filter===f?"filter active":"filter"}>{f}</button>)}</div><h2>Assignments</h2>{agenda(tasks.filter(t=>filter==="All"||(filter==="Completed"?done.includes(t.id):!done.includes(t.id))))}</section>}
    {tab==="Week"&&<section><div className="week-strip">{days.map((d,i)=><button key={d} className={i===day?"day active":"day"} aria-pressed={i===day} onClick={()=>setDay(i)}><span>{d}</span><strong>{14+i}</strong></button>)}</div><h2>{days[day]}, December {14+day}</h2>{agenda(day===2?tasks:[])}</section>}
    {tab==="Settings"&&<section className="settings-page"><h2>Appearance</h2><div className="group settings-group">{["system","light","dark"].map(mode=><button key={mode} className="settings-row" onClick={()=>setTheme(mode)}><span>{mode[0].toUpperCase()+mode.slice(1)}</span>{theme===mode&&<Icon name="check" className="accent"/>}</button>)}</div><h2>Connections</h2><div className="group settings-group"><div className="settings-row">Canvas <span className="muted">Not connected</span></div><div className="settings-row">Calendar <span className="muted">Not connected</span></div></div></section>}
  </main>
  <nav className="mobile-nav" aria-label="Main navigation">{tabs.map(item=><button key={item.name} className={tab===item.name?"mobile-tab active":"mobile-tab"} aria-current={tab===item.name?"page":undefined} onClick={()=>navigate(item.name)}><Icon name={item.icon}/><span>{item.name}</span></button>)}</nav>
  {selected&&<div className="overlay" onClick={()=>setSelected(null)}><section className="sheet" role="dialog" aria-modal="true" aria-label="Assignment details" onClick={e=>e.stopPropagation()}><div className="sheet-header"><span className={`course-icon ${selected.color}`}><Icon name={selected.icon}/></span><button autoFocus className="round-button" aria-label="Close details" onClick={()=>setSelected(null)}><Icon name="close"/></button></div><p className="muted">{selected.course} · {selected.assignment}</p><h2>{selected.title}</h2><p className="muted">Due {selected.due} · {selected.duration} min planned</p><h3>Action plan</h3><ol className="steps">{selected.steps.map(s=><li key={s}>{s}</li>)}</ol><button className="primary-button" onClick={()=>start(selected)}><Icon name="play"/> Start focus</button></section></div>}
  {focus&&<div className="focus-bar"><span className="focus-symbol"><Icon name="clock"/></span><div className="focus-details"><strong>{focus.title}</strong><span className="muted">{time} · {running?"Focusing":"Paused"}</span></div><button className="round-button" aria-label={running?"Pause timer":"Resume timer"} onClick={()=>setRunning(v=>!v)}><Icon name={running?"pause":"play"}/></button><button className="round-button" aria-label="End focus session" onClick={()=>{setRunning(false);setFocus(null);setElapsed(0)}}><Icon name="close"/></button></div>}
 </div>;
}
