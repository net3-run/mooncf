///|
test "affected rows command tags" {
  assert_eq(@cfpg.affected_rows_from_tag("INSERT 0 3"), 3L)
  assert_eq(@cfpg.affected_rows_from_tag("UPDATE 7"), 7L)
  assert_eq(@cfpg.affected_rows_from_tag("DELETE 2"), 2L)
  assert_eq(@cfpg.affected_rows_from_tag("SELECT 5"), 5L)
  assert_eq(@cfpg.affected_rows_from_tag("CREATE TABLE"), 0L)
}

///|
test "result set column helpers" {
  let result = @cfpg.ResultSet::empty(command_tag="SELECT 0")
  assert_eq(result.column_names().length(), 0)
  assert_eq(result.row_count(), 0)
  assert_eq(result.column_index("x"), None)
  assert_true(result.get(0, "x") is None)
}
