import { record } from "../_shared/http.ts";

function boundedText(value: unknown, limit: number): value is string {
  return typeof value === "string" && value.trim().length > 0 && value.length <= limit;
}

function strings(value: unknown, maxItems: number, maxLength: number): value is string[] {
  return Array.isArray(value) && value.length <= maxItems && value.every((item) => boundedText(item, maxLength));
}

function positive(value: unknown, integer = false): value is number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 &&
    value <= 100_000_000 && (!integer || Number.isSafeInteger(value));
}

export function validatePlan(value: unknown) {
  if (!record(value) || !boundedText(value.goal_title, 160) ||
      !boundedText(value.completion_criteria, 2000) ||
      !positive(value.estimated_total_minutes, true) || !strings(value.assumptions, 30, 1000) ||
      !strings(value.warnings, 30, 1000) || !Array.isArray(value.milestones) ||
      value.milestones.length < 1 || value.milestones.length > 100) {
    throw new Error("invalid_plan");
  }
  const dependencyGraph = new Map<string, string[]>();
  let total = 0;
  let required = 0;
  const milestones = value.milestones.map((milestone: unknown) => {
    if (!record(milestone) || !boundedText(milestone.title, 200) ||
        typeof milestone.order !== "number" || !Number.isSafeInteger(milestone.order) ||
        milestone.order < 0 || milestone.order > 200 || !Array.isArray(milestone.tasks) ||
        milestone.tasks.length < 1 || milestone.tasks.length > 200) throw new Error("invalid_milestone");
    const tasks = milestone.tasks.map((task: unknown) => {
      if (!record(task) || !boundedText(task.id, 80) || !boundedText(task.title, 240) ||
          !positive(task.estimated_minutes, true) || !positive(task.target_quantity) ||
          (task.priority !== "required" && task.priority !== "optional") ||
          typeof task.splittable !== "boolean" ||
          (task.completion_unit !== "minutes" && task.completion_unit !== "count" &&
           task.completion_unit !== "pages" && task.completion_unit !== "checklist") ||
          !strings(task.dependencies, 199, 80) || new Set(task.dependencies).size !== task.dependencies.length ||
          dependencyGraph.has(task.id) || dependencyGraph.size >= 200) throw new Error("invalid_task");
      dependencyGraph.set(task.id, task.dependencies);
      total += task.estimated_minutes;
      if (task.priority === "required") required++;
      return {
        id: task.id, title: task.title, estimated_minutes: task.estimated_minutes,
        target_quantity: task.target_quantity, priority: task.priority, splittable: task.splittable,
        completion_unit: task.completion_unit, dependencies: task.dependencies,
      };
    });
    return { title: milestone.title, order: milestone.order, tasks };
  });
  if (required === 0) throw new Error("required_task_missing");

  const visiting = new Set<string>();
  const visited = new Set<string>();
  function visit(id: string) {
    if (visited.has(id)) return;
    const dependencies = dependencyGraph.get(id);
    if (!dependencies) throw new Error("unknown_dependency");
    if (visiting.has(id)) throw new Error("cyclic_dependency");
    visiting.add(id);
    dependencies.forEach(visit);
    visiting.delete(id);
    visited.add(id);
  }
  dependencyGraph.forEach((_, id) => visit(id));

  const warnings = [...value.warnings];
  const corrected = Math.abs(value.estimated_total_minutes - total) > total * 0.1;
  if (corrected) warnings.push("전체 예상 시간을 작업별 예상 시간 합계로 조정했어요.");
  return {
    goal_title: value.goal_title, completion_criteria: value.completion_criteria,
    estimated_total_minutes: corrected ? total : value.estimated_total_minutes,
    assumptions: value.assumptions, warnings, milestones,
  };
}
