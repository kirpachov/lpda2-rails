# frozen_string_literal: true

require "rails_helper"

RSpec.describe XlsxFile do
  def open_xlsx(content)
    Tempfile.create(["xlsx_file_spec", ".xlsx"], binmode: true) do |file|
      file.write(content)
      file.flush
      yield Roo::Excelx.new(file.path)
    end
  end

  def rows_of(*rows)
    content = described_class.generate do |xlsx|
      xlsx.add_sheet("Sheet") { |sheet| rows.each { |row| sheet << row } }
    end

    open_xlsx(content) { |file| (1..file.last_row).map { |index| file.row(index) } }
  end

  it "keeps numbers as numbers, and leaves empty cells for nil values" do
    expect(rows_of(%w[a b c d], [1, 2.5, nil, "x"])).to eq [%w[a b c d], [1, 2.5, nil, "x"]]
  end

  it "keeps special characters, spaces and new lines" do
    row = ["<b>Tom & \"Jerry\"</b>", "  è 🍕 ", "first\nsecond", "=1+1", "007"]

    expect(rows_of(row)).to eq [row]
  end

  it "removes characters that would make the file invalid" do
    expect(rows_of(["a\u0000b\u000Bc"])).to eq [["abc"]]
  end

  it "supports more than 26 columns" do
    row = (1..30).to_a

    expect(rows_of(row)).to eq [row]
  end

  it "writes sheets in the given order" do
    content = described_class.generate do |xlsx|
      xlsx.add_sheet("Second & last") { |sheet| sheet << ["b"] }
      xlsx.add_sheet("First") { |sheet| sheet << ["a"] }
    end

    open_xlsx(content) do |file|
      expect(file.sheets).to eq ["Second & last", "First"]
      expect(file.sheet("First").row(1)).to eq ["a"]
      expect(file.sheet("Second & last").row(1)).to eq ["b"]
    end
  end
end
