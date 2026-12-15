import java.nio.charset.StandardCharsets
import java.nio.file.{Files, Path, Paths}
import scala.collection.mutable

object Main {
  final case class Table(headers: Vector[String], rows: Vector[Vector[String]])
  final case class Column(kind: String, values: Vector[String] = Vector.empty)
  private val decimal = "[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?".r

  def fail(line: Int, message: String): Nothing =
    throw new IllegalArgumentException(s"Line $line: $message")

  def validName(name: String): Boolean =
    name.nonEmpty && (name.head == '_' || Character.isLetter(name.codePointAt(0)))

  def checkText(text: String, line: Int): Unit =
    if (text.exists(ch => ch < ' ' || ch == 127.toChar))
      fail(line, "control characters inside fields are unsupported")

  def readTable(path: Path): Table = {
    val text = Files.readString(path, StandardCharsets.UTF_8).stripPrefix("\uFEFF")
    val normalized = text.replace("\r\n", "\n").replace('\r', '\n')
    val split = normalized.split("\n", -1).toVector
    val lines = if (normalized.endsWith("\n")) split.dropRight(1) else split
    val headers = lines.head.split("\t", -1).toVector
    if (headers.exists(name => !validName(name))) fail(1, "headers must start with a letter or underscore")
    headers.foreach(checkText(_, 1))
    if (headers.distinct.size != headers.size) fail(1, "duplicate header")
    val rows = lines.drop(1).zipWithIndex.map { case (line, index) =>
      val fields = line.split("\t", -1).toVector
      if (fields.size != headers.size) fail(index + 2, "wrong number of fields")
      fields.foreach(checkText(_, index + 2))
      fields
    }
    Table(headers, rows)
  }

  def isNumeric(value: String): Boolean =
    decimal.pattern.matcher(value).matches() &&
      java.lang.Double.isFinite(java.lang.Double.parseDouble(value))

  def inferColumns(table: Table): Vector[Column] =
    table.headers.indices.map { index =>
      val present = table.rows.map(_(index)).filter(_.nonEmpty)
      if (present.isEmpty) Column("STRING")
      else if (present.forall(isNumeric)) Column("NUMERIC")
      else {
        val distinct = mutable.LinkedHashSet.empty[String]
        present.foreach(distinct.add)
        if (distinct.size <= 10) Column("NOMINAL", distinct.toVector)
        else Column("STRING")
      }
    }.toVector

  def quote(text: String): String = "'" + text.flatMap {
    case '\\' => "\\\\"
    case '\'' => "\\'"
    case '"' => "\\\""
    case ch => ch.toString
  } + "'"

  def buildArff(table: Table, relation: String): String = {
    if (!validName(relation)) fail(1, "relation must start with a letter or underscore")
    checkText(relation, 1)
    val columns = inferColumns(table)
    val output = new StringBuilder
    output.append("@RELATION ").append(quote(relation)).append("\n\n")
    table.headers.zip(columns).foreach { case (name, column) =>
      val description = if (column.kind == "NOMINAL") column.values.map(quote).mkString("{", ",", "}") else column.kind
      output.append("@ATTRIBUTE ").append(quote(name)).append(' ').append(description).append('\n')
    }
    output.append("\n@DATA\n")
    table.rows.foreach { row =>
      val fields = row.zip(columns).map { case (value, column) =>
        if (value.isEmpty) "?"
        else if (column.kind == "NUMERIC") value
        else quote(value)
      }
      output.append(fields.mkString(",")).append('\n')
    }
    output.toString
  }

  def saveNew(path: Path, text: String): Unit = {
    val target = path.toAbsolutePath
    if (Files.exists(target)) throw new IllegalArgumentException("Output already exists; choose a new file name")
    if (!Files.isDirectory(target.getParent)) throw new IllegalArgumentException("Output directory does not exist")
    val temporary = Files.createTempFile(target.getParent, "arff-", ".tmp")
    try {
      Files.writeString(temporary, text, StandardCharsets.UTF_8)
      Files.move(temporary, target)
    } finally Files.deleteIfExists(temporary)
  }

  def main(args: Array[String]): Unit = {
    try {
      if (args.sameElements(Array("--help"))) {
        println("Usage: scala Main <input.tsv> <output.arff> <relation>")
      } else {
        if (args.length != 3) throw new IllegalArgumentException("Use --help for arguments")
        val table = readTable(Paths.get(args(0)))
        val result = buildArff(table, args(2))
        saveNew(Paths.get(args(1)), result)
        println(s"Saved: ${args(1)}; columns: ${table.headers.size}; rows: ${table.rows.size}")
      }
    } catch {
      case error: Exception =>
        Console.err.println("Error: " + error.getMessage)
        sys.exit(2)
    }
  }
}
