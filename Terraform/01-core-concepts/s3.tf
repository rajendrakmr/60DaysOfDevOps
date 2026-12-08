resource "aws_s3_bucket" "demo_s3_bucket" {
  bucket        = "terraform-010101-demo-bucket" 
  tags = {
    Name       = "My Bucket"
    Enviroment = "Dev"
  }


}
